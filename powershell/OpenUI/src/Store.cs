// Reactive state store (language.md 5.1). Defaults never overwrite values the user
// produced; keys are never deleted by a re-parse.
using System;
using System.Collections.Generic;

namespace OpenUI.Core
{
    public sealed class Store
    {
        private readonly OMap _state = new OMap();
        private readonly HashSet<string> _pristine = new HashSet<string>();

        public event Action Changed;

        private void Emit() { Action h = Changed; if (h != null) h(); }

        public object GetValue(string name) { return _state.Get(name); }
        public bool Has(string name) { return _state.Has(name); }

        public void SetValue(string name, object value) { SetValue(name, value, false); }

        public void SetValue(string name, object value, bool pristine)
        {
            if (pristine) _pristine.Add(name); else _pristine.Remove(name);
            if (_state.Has(name) && ShallowSame(_state.Get(name), value)) return;
            _state.Set(name, value);
            Emit();
        }

        public OMap Snapshot() { return _state.Clone(); }

        public void Initialize(OMap defaults, OMap persisted)
        {
            bool did = false;
            if (persisted != null)
            {
                foreach (KeyValuePair<string, object> kv in persisted)
                {
                    _pristine.Remove(kv.Key);
                    if (!_state.Has(kv.Key) || !Ast.Same(_state.Get(kv.Key), kv.Value))
                    {
                        _state.Set(kv.Key, kv.Value);
                        did = true;
                    }
                }
            }
            foreach (KeyValuePair<string, object> kv in defaults)
            {
                if (!_state.Has(kv.Key))
                {
                    _state.Set(kv.Key, kv.Value);
                    _pristine.Add(kv.Key);
                    did = true;
                }
                else if (_pristine.Contains(kv.Key) && !Ast.Same(_state.Get(kv.Key), kv.Value))
                {
                    _state.Set(kv.Key, kv.Value);
                    did = true;
                }
            }
            if (did) Emit();
        }

        public void Clear() { _state.Clear(); _pristine.Clear(); }

        private static bool ShallowSame(object a, object b)
        {
            if (Ast.Same(a, b)) return true;
            OMap ma = a as OMap, mb = b as OMap;
            if (ma != null && mb != null)
            {
                if (ma.Count != mb.Count) return false;
                foreach (KeyValuePair<string, object> kv in ma)
                    if (!mb.Has(kv.Key) || !Ast.Same(kv.Value, mb.Get(kv.Key))) return false;
                return true;
            }
            return false;
        }
    }
}
