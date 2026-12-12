// Incremental Server-Sent Events parser for OpenAI-style streams. Feed raw bytes as they
// arrive. A System.Text.Decoder carries partial multi-byte UTF-8 sequences across feeds,
// so a code point split across two network chunks stays intact.
using System;
using System.Collections.Generic;
using System.Text;

namespace OpenUI.Net
{
    using OpenUI.Core;

    /// <summary>One interpreted chat-completions event.</summary>
    public sealed class SseEvent
    {
        public bool Done;
        public string Text = "";
        public string Error = "";
    }

    public sealed class SseParser
    {
        private readonly Decoder _decoder = new UTF8Encoding(false, false).GetDecoder();
        private readonly StringBuilder _line = new StringBuilder();
        private readonly List<string> _data = new List<string>();
        private bool _pendingCr;

        /// <summary>Append bytes; returns the payloads (joined data: lines) of all events they completed.</summary>
        public List<string> Feed(byte[] bytes) { return Feed(bytes, 0, bytes.Length); }

        public List<string> Feed(byte[] bytes, int offset, int count)
        {
            char[] chars = new char[_decoder.GetCharCount(bytes, offset, count)];
            int n = _decoder.GetChars(bytes, offset, count, chars, 0);
            List<string> events = new List<string>();
            for (int i = 0; i < n; i++)
            {
                char c = chars[i];
                if (_pendingCr)
                {
                    _pendingCr = false;
                    if (c == '\n') continue; // second half of CRLF
                }
                if (c == '\n') EndLine(events);
                else if (c == '\r') { EndLine(events); _pendingCr = true; }
                else _line.Append(c);
            }
            return events;
        }

        /// <summary>End of stream: flush an unterminated last line and any pending event.</summary>
        public List<string> Finish()
        {
            List<string> events = new List<string>();
            char[] tail = new char[8];
            int n = _decoder.GetChars(new byte[0], 0, 0, tail, 0, true);
            for (int i = 0; i < n; i++) _line.Append(tail[i]);
            if (_line.Length > 0) EndLine(events);
            Dispatch(events);
            return events;
        }

        private void EndLine(List<string> events)
        {
            string line = _line.ToString();
            _line.Length = 0;
            if (line == "") Dispatch(events);
            else if (line.StartsWith(":", StringComparison.Ordinal)) return; // comment / keep-alive
            else if (line.StartsWith("data:", StringComparison.Ordinal))
            {
                string v = line.Substring(5);
                if (v.StartsWith(" ", StringComparison.Ordinal)) v = v.Substring(1);
                _data.Add(v);
            }
            // other fields (event:, id:, retry:) are irrelevant for chat completions
        }

        private void Dispatch(List<string> events)
        {
            if (_data.Count == 0) return;
            events.Add(string.Join("\n", _data.ToArray()));
            _data.Clear();
        }

        /// <summary>Interpret one event payload of a chat-completions stream.</summary>
        public static SseEvent ParseEvent(string data)
        {
            SseEvent o = new SseEvent();
            string s = data.Trim();
            if (s == "[DONE]") { o.Done = true; return o; }
            object parsed;
            if (!Json.TryParse(s, out parsed)) return o; // tolerate non-JSON keep-alive payloads silently
            OMap j = parsed as OMap;
            if (j == null) return o;
            object err = j.Get("error");
            if (err != null)
            {
                OMap em = err as OMap;
                if (em != null) o.Error = em.Get("message") != null ? Ecma.ToJsString(em.Get("message")) : Json.Stringify(em);
                else o.Error = Ecma.ToJsString(err);
                return o;
            }
            List<object> choices = j.Get("choices") as List<object>;
            if (choices != null && choices.Count > 0 && choices[0] is OMap)
            {
                OMap c = (OMap)choices[0];
                OMap d = c.Get("delta") as OMap;
                OMap msg = c.Get("message") as OMap;
                if (d != null && d.Get("content") is string) o.Text = (string)d.Get("content");
                else if (c.Get("text") is string) o.Text = (string)c.Get("text");
                else if (msg != null && msg.Get("content") is string) o.Text = (string)msg.Get("content");
            }
            return o;
        }
    }
}
