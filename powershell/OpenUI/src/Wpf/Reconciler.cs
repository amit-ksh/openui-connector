// Keeps a WPF panel in step with a Runtime's evaluated tree.
//
//   WpfReconciler r = new WpfReconciler(theme);
//   r.Bind(runtime, stackPanel);       // follows runtime.TreeChanged
//   runtime.PushChunk(text, false);    // as chunks arrive; one reconcile per dispatcher frame
//
// Controls are keyed by component name + componentId/statementId (or the position) inside
// their parent slot, so a growing stream appends controls and never rebuilds the ones that
// already exist. Update() only assigns what differs, so focus and the caret in a TextBox,
// the selected tab and an open dropdown survive every pass.
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using OpenUI.Core;

namespace OpenUI.Wpf
{
    /// <summary>Bookkeeping stored in FrameworkElement.Tag of every managed control.</summary>
    public sealed class Meta
    {
        public string Key = "", TypeName = "", Shape = "", Form = "";
        public OMap Node;
        public WpfComponent Comp;
        public readonly Dictionary<string, object> Data = new Dictionary<string, object>();
    }

    /// <summary>Renderer of one OpenUI component name. Stateless: per-node state lives on the control.</summary>
    public abstract class WpfComponent
    {
        /// <summary>When this changes the control is replaced instead of updated.</summary>
        public virtual string Shape(OMap node) { return ""; }
        public abstract FrameworkElement Create(RenderCtx ctx, OMap node);
        public abstract void Update(FrameworkElement control, OMap node, RenderCtx ctx);
        /// <summary>The control is going away (close windows, stop timers).</summary>
        public virtual void Drop(FrameworkElement control, RenderCtx ctx) { }
    }

    public sealed class DelegateComponent : WpfComponent
    {
        private readonly Func<RenderCtx, OMap, FrameworkElement> _create;
        private readonly Action<FrameworkElement, OMap, RenderCtx> _update;
        private readonly Func<OMap, string> _shape;
        private readonly Action<FrameworkElement, RenderCtx> _drop;
        public DelegateComponent(Func<RenderCtx, OMap, FrameworkElement> create, Action<FrameworkElement, OMap, RenderCtx> update)
            : this(create, update, null, null) { }
        public DelegateComponent(Func<RenderCtx, OMap, FrameworkElement> create, Action<FrameworkElement, OMap, RenderCtx> update,
            Func<OMap, string> shape, Action<FrameworkElement, RenderCtx> drop)
        {
            _create = create; _update = update; _shape = shape; _drop = drop;
        }
        public override string Shape(OMap node) { return _shape == null ? "" : _shape(node); }
        public override FrameworkElement Create(RenderCtx ctx, OMap node) { return _create(ctx, node); }
        public override void Update(FrameworkElement c, OMap node, RenderCtx ctx) { _update(c, node, ctx); }
        public override void Drop(FrameworkElement c, RenderCtx ctx) { if (_drop != null) _drop(c, ctx); }
    }

    public sealed class Spec
    {
        public string Key;
        public WpfComponent Comp;
        public OMap Node;
    }

    /// <summary>Services shared by the component renderers.</summary>
    public sealed class RenderCtx
    {
        public Runtime Rt;
        public Theme Theme;
        public readonly Dictionary<string, WpfComponent> Components = new Dictionary<string, WpfComponent>();
        /// <summary>Optional hook for Image: (src) -> ImageSource. Default: local files only.</summary>
        public Func<string, ImageSource> ImageResolver;
        /// <summary>Tests: show Modal windows far off screen.</summary>
        public bool Offscreen;
        /// <summary>Owner window for Modal windows (optional).</summary>
        public Window Owner;
        /// <summary>Component faults caught while rendering (never thrown into the dispatcher).</summary>
        public readonly List<string> Faults = new List<string>();
        /// <summary>> 0 while the renderer itself writes into controls (events must not echo back).</summary>
        public int Updating;
        private readonly WpfComponent _text = Components_Text();
        private WpfComponent _unknown;

        private static WpfComponent Components_Text() { return StdComponents.TextLeaf(); }

        public RenderCtx(Theme theme)
        {
            Theme = theme;
            _unknown = StdComponents.Unknown();
        }

        public void Register(string name, WpfComponent comp) { Components[name] = comp; }

        // ---- prop helpers --------------------------------------------------------------

        public static string Text(object v)
        {
            if (v == null || Ast.IsInvalid(v) || Ast.IsUndefined(v) || v is OMap || v is List<object> || v is Node) return "";
            return Ecma.ToJsString(v);
        }

        public static double Num(object v, double fallback)
        {
            if (v is double) return (double)v;
            return fallback;
        }

        public static List<object> List(object v) { return v as List<object> ?? new List<object>(); }

        public static bool Is(object v, string s) { return v is string && (string)v == s; }

        public static string Str(object v, string fallback)
        {
            string s = v as string;
            return s ?? fallback;
        }

        // ---- node and field access -----------------------------------------------------

        public static Meta MetaOf(DependencyObject d)
        {
            FrameworkElement fe = d as FrameworkElement;
            return fe == null ? null : fe.Tag as Meta;
        }

        public static OMap PropsOf(FrameworkElement c)
        {
            Meta m = MetaOf(c);
            return m != null && m.Node != null ? (m.Node.Get("props") as OMap ?? new OMap()) : new OMap();
        }

        public static string FormOf(FrameworkElement c)
        {
            Meta m = MetaOf(c);
            return m == null ? "" : m.Form;
        }

        public bool Streaming { get { return Rt != null && Rt.Streaming; } }

        public object ReadField(FrameworkElement c)
        {
            OMap props = PropsOf(c);
            object bound = props.Get("value");
            if (Ast.IsReactiveAssign(bound)) return Rt.GetBindingValue((OMap)bound);
            return Rt.GetFieldValue(FormOf(c), Text(props.Get("name")));
        }

        public void WriteField(FrameworkElement c, string componentType, object value)
        {
            if (Updating > 0) return;
            OMap props = PropsOf(c);
            object bound = props.Get("value");
            if (Ast.IsReactiveAssign(bound)) Rt.SetBinding((OMap)bound, value);
            else Rt.SetFieldValue(FormOf(c), componentType, Text(props.Get("name")), value);
        }

        public void ApplyDefault(FrameworkElement c, string componentType, object defaultValue)
        {
            OMap props = PropsOf(c);
            if (Ast.IsReactiveAssign(props.Get("value"))) return;
            string name = Text(props.Get("name"));
            string form = FormOf(c);
            Rt.ApplyDefault(form, componentType, name, Rt.GetFieldValue(form, name), defaultValue);
        }

        public void Press(string label, FrameworkElement c, object action)
        {
            Rt.TriggerAction(label, FormOf(c), action, null);
        }

        // ---- keyed reconciliation ------------------------------------------------------

        /// <summary>Reconcile items (elements, strings, numbers, nested lists) as the managed children of parent.</summary>
        public void SyncChildren(Panel parent, object items, string slot, string form)
        {
            List<Spec> specs = new List<Spec>();
            CollectSpecs(items, specs);
            SyncSpecs(parent, specs, slot, form);
        }

        public Spec TextSpec(string key, string text, string variant)
        {
            OMap n = new OMap().Put("text", text).Put("variant", variant);
            Spec s = new Spec();
            s.Key = "t:" + key; s.Comp = _text; s.Node = n;
            return s;
        }

        private void CollectSpecs(object items, List<Spec> output)
        {
            List<object> list = items as List<object>;
            if (list != null)
            {
                foreach (object item in list) CollectSpecs(item, output);
                return;
            }
            int i = output.Count;
            if (Ast.IsElement(items))
            {
                OMap el = (OMap)items;
                string typeName = (string)el.Get("typeName");
                WpfComponent comp;
                if (!Components.TryGetValue(typeName, out comp)) comp = _unknown;
                object id = el.Get("componentId") ?? el.Get("statementId");
                Spec s = new Spec();
                s.Key = typeName + ":" + (id == null ? "#" + i : id.ToString());
                s.Comp = comp; s.Node = el;
                output.Add(s);
            }
            else if (items is string || items is double || items is bool)
                output.Add(TextSpec("#" + i, Text(items), ""));
        }

        public void SyncSpecs(Panel parent, List<Spec> specs, string slot, string form)
        {
            string prefix = slot + "|";
            Dictionary<string, FrameworkElement> existing = new Dictionary<string, FrameworkElement>();
            int pos = 0;
            foreach (UIElement u in parent.Children)
            {
                FrameworkElement fe = u as FrameworkElement;
                Meta m = fe == null ? null : fe.Tag as Meta;
                if (m != null && m.Key.StartsWith(prefix, StringComparison.Ordinal)) existing[m.Key] = fe;
                else pos++;
            }
            HashSet<string> used = new HashSet<string>();
            foreach (Spec spec in specs)
            {
                string key = prefix + spec.Key;
                while (used.Contains(key)) key += "'";
                used.Add(key);
                string typeName = spec.Node.Get("typeName") as string ?? "_text";
                string shape = spec.Comp.Shape(spec.Node);
                FrameworkElement c, fresh = null;
                existing.TryGetValue(key, out c);
                if (c != null)
                {
                    Meta cm = (Meta)c.Tag;
                    if (cm.TypeName != typeName || cm.Shape != shape || cm.Comp != spec.Comp)
                    {
                        existing.Remove(key);
                        Drop(parent, c);
                        c = null;
                    }
                }
                if (c == null)
                {
                    try { c = spec.Comp.Create(this, spec.Node); }
                    catch (Exception ex)
                    {
                        Faults.Add(typeName + ": " + ex.Message);
                        c = new TextBlock();
                    }
                    Meta nm = new Meta();
                    nm.Key = key; nm.TypeName = typeName; nm.Shape = shape; nm.Comp = spec.Comp;
                    c.Tag = nm;
                    parent.Children.Insert(Math.Min(pos, parent.Children.Count), c);
                    if (Streaming) fresh = c;
                }
                else if (pos >= parent.Children.Count || !ReferenceEquals(parent.Children[pos], c))
                {
                    parent.Children.Remove(c);
                    parent.Children.Insert(Math.Min(pos, parent.Children.Count), c);
                }
                pos++;
                Meta meta = (Meta)c.Tag;
                meta.Node = spec.Node;
                meta.Form = form;
                Updating++;
                try { spec.Comp.Update(c, spec.Node, this); }
                catch (Exception ex) { Faults.Add(typeName + ": " + ex.Message); }
                finally { Updating--; }
                if (fresh != null) Motion.Enter(fresh);
            }
            foreach (KeyValuePair<string, FrameworkElement> kv in existing)
                if (!used.Contains(kv.Key)) Drop(parent, kv.Value);
        }

        private void Drop(Panel parent, FrameworkElement c)
        {
            DropTree(c);
            parent.Children.Remove(c);
        }

        /// <summary>Call Drop on every managed control below (and including) d.</summary>
        public void DropTree(DependencyObject d)
        {
            FrameworkElement fe = d as FrameworkElement;
            Meta m = fe == null ? null : fe.Tag as Meta;
            if (m != null && m.Comp != null)
            {
                try { m.Comp.Drop(fe, this); } catch (Exception ex) { Faults.Add("drop: " + ex.Message); }
            }
            foreach (object child in LogicalTreeHelper.GetChildren(d))
            {
                DependencyObject cd = child as DependencyObject;
                if (cd != null) DropTree(cd);
            }
        }
    }

    public sealed class WpfReconciler
    {
        public readonly RenderCtx Ctx;
        public Runtime Rt;
        public Panel Host;
        /// <summary>After each pass with that pass's runtime errors.</summary>
        public event Action<List<OMap>> Reconciled;
        public int ReconcileCount;
        public List<OMap> LastErrors = new List<OMap>();
        /// <summary>False: the caller invokes Reconcile() itself.</summary>
        public bool AutoSchedule = true;
        private bool _dirty, _scheduled, _reconciling;

        public WpfReconciler(Theme theme)
        {
            Ctx = new RenderCtx(theme);
            StdComponents.RegisterAll(Ctx);
        }

        public void Register(string name, WpfComponent comp) { Ctx.Register(name, comp); }

        public void Bind(Runtime rt, Panel host)
        {
            Unbind();
            Rt = rt; Host = host; Ctx.Rt = rt;
            rt.TreeChanged += RequestReconcile;
            RequestReconcile();
        }

        public void Unbind()
        {
            if (Rt != null) Rt.TreeChanged -= RequestReconcile;
            if (Host != null) Ctx.SyncChildren(Host, null, "root", "");
            Rt = null; Host = null; Ctx.Rt = null;
            _dirty = false;
        }

        /// <summary>Mark dirty; the pass runs once per dispatcher frame (Render priority).</summary>
        public void RequestReconcile()
        {
            _dirty = true;
            if (!AutoSchedule || _scheduled || Host == null) return;
            _scheduled = true;
            Host.Dispatcher.BeginInvoke(DispatcherPriority.Render, new Action(Pump));
        }

        private void Pump()
        {
            _scheduled = false;
            if (_dirty) { _dirty = false; Reconcile(); }
        }

        /// <summary>Run a pending pass now (also used by tests).</summary>
        public void Flush() { if (_dirty) { _dirty = false; Reconcile(); } }

        public void Reconcile()
        {
            if (Rt == null || Host == null || _reconciling) return;
            _reconciling = true;
            try
            {
                EvalTreeResult r = Rt.EvaluateTree();
                LastErrors = r.Errors;
                Ctx.SyncChildren(Host, r.Tree, "root", "");
                ReconcileCount++;
            }
            finally { _reconciling = false; }
            Action<List<OMap>> h = Reconciled;
            if (h != null) h(LastErrors);
        }
    }
}
