// Insertion-ordered string-keyed map with JavaScript Map semantics: re-setting an
// existing key keeps its original position. (Dictionary enumeration order is not
// guaranteed once entries have been removed, so the core never relies on it.)
using System;
using System.Collections;
using System.Collections.Generic;

namespace OpenUI.Core
{
    public class OrderedMap<T> : IEnumerable<KeyValuePair<string, T>>
    {
        private readonly Dictionary<string, T> _d = new Dictionary<string, T>();
        private readonly List<string> _keys = new List<string>();

        public int Count { get { return _keys.Count; } }

        public bool Has(string key) { return _d.ContainsKey(key); }

        /// <summary>Value for key, or default(T) when absent.</summary>
        public T Get(string key)
        {
            T v;
            return _d.TryGetValue(key, out v) ? v : default(T);
        }

        public bool TryGet(string key, out T value) { return _d.TryGetValue(key, out value); }

        public T this[string key]
        {
            get { return Get(key); }
            set { Set(key, value); }
        }

        public void Set(string key, T value)
        {
            if (!_d.ContainsKey(key)) _keys.Add(key);
            _d[key] = value;
        }

        public bool Remove(string key)
        {
            if (!_d.Remove(key)) return false;
            _keys.Remove(key);
            return true;
        }

        public void Clear() { _d.Clear(); _keys.Clear(); }

        /// <summary>Snapshot of the keys in insertion order.</summary>
        public List<string> Keys() { return new List<string>(_keys); }

        public List<T> Values()
        {
            List<T> r = new List<T>(_keys.Count);
            for (int i = 0; i < _keys.Count; i++) r.Add(_d[_keys[i]]);
            return r;
        }

        protected void CopyInto(OrderedMap<T> target)
        {
            for (int i = 0; i < _keys.Count; i++) target.Set(_keys[i], _d[_keys[i]]);
        }

        public IEnumerator<KeyValuePair<string, T>> GetEnumerator()
        {
            List<string> snap = Keys();
            for (int i = 0; i < snap.Count; i++)
            {
                T v;
                if (_d.TryGetValue(snap[i], out v)) yield return new KeyValuePair<string, T>(snap[i], v);
            }
        }

        IEnumerator IEnumerable.GetEnumerator() { return GetEnumerator(); }
    }

    /// <summary>
    /// A JSON-like object: string keys in insertion order, values are null, bool, double,
    /// string, List&lt;object&gt;, OMap, or (inside runtime trees) Node.
    /// </summary>
    public class OMap : OrderedMap<object>
    {
        public OMap() { }

        /// <summary>Fluent setter: new OMap().Put("a", 1.0).Put("b", "x").</summary>
        public OMap Put(string key, object value) { Set(key, value); return this; }

        /// <summary>Shallow copy.</summary>
        public OMap Clone() { OMap c = new OMap(); CopyInto(c); return c; }
    }
}
