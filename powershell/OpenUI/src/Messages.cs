// Chat history building and the stored-message protocol (spec prompt.md sections 6 and 7).
//
// Stored form (what a host persists):
//   assistant: "]]>openui:content?library=id%40ver\n<program>\n]]>openui:end"
//   user action: "]]>openui:content\n<message>\n]]>openui:context\n[\"User clicked: <message>\", {formState}, <context>]"
// Model-visible form: markers and context/form-state sections of assistant turns are
// dropped (program text only); an action turn becomes "<message>\ncontext and form values = <JSON>".
using System;
using System.Collections.Generic;
using System.Text;

namespace OpenUI.Net
{
    using OpenUI.Core;

    public sealed class StoredMessage
    {
        public bool HasMarkers;
        public string Content = "";
        public string Context = "";
    }

    public static class Messages
    {
        public const string Marker = "]]>openui:";
        public const string ContentMarker = "]]>openui:content";

        private static string UriEncode(string s)
        {
            StringBuilder sb = new StringBuilder();
            foreach (byte b in Encoding.UTF8.GetBytes(s))
            {
                char c = (char)b;
                if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~')
                    sb.Append(c);
                else sb.Append('%').Append(b.ToString("X2"));
            }
            return sb.ToString();
        }

        /// <summary>Wrap a program as a stored assistant message.</summary>
        public static string WrapStored(string source) { return WrapStored(source, "", "", true); }

        public static string WrapStored(string source, string libraryId, string libraryVersion, bool complete)
        {
            string head = ContentMarker;
            if (libraryId != "")
            {
                string lib = libraryVersion == "" ? libraryId : libraryId + "@" + libraryVersion;
                head += "?library=" + UriEncode(lib).Replace("%20", "+");
            }
            string s = head + "\n" + source;
            if (complete) s += "\n" + Marker + "end";
            return s;
        }

        /// <summary>Stored user turn for an action: message plus ["User clicked: msg", formState, context?].</summary>
        public static string WrapUserAction(string message, OMap formState, object context)
        {
            List<object> ctx = new List<object>();
            ctx.Add("User clicked: " + message);
            ctx.Add(formState ?? new OMap());
            if (context != null) ctx.Add(context);
            return ContentMarker + "\n" + message + "\n" + Marker + "context\n" + Json.Stringify(ctx);
        }

        /// <summary>Split a stored message. The last content section wins; a content marker in the middle of a line starts a new line there.</summary>
        public static StoredMessage ParseStored(string text)
        {
            List<string> lines = new List<string>();
            foreach (string raw in text.Replace("\r\n", "\n").Split('\n'))
            {
                string line = raw;
                while (true)
                {
                    int at = line.Length > 1 ? line.IndexOf(ContentMarker, 1, StringComparison.Ordinal) : -1;
                    if (line.StartsWith(Marker, StringComparison.Ordinal) || at < 0) break;
                    int after = at + ContentMarker.Length;
                    if (after == line.Length || line[after] == '?')
                    {
                        lines.Add(line.Substring(0, at));
                        line = line.Substring(at);
                    }
                    else break;
                }
                lines.Add(line);
            }
            bool hasMarkers = false;
            List<string> content = new List<string>();
            List<string> context = new List<string>();
            string kind = "";
            foreach (string line in lines)
            {
                if (line.StartsWith(Marker, StringComparison.Ordinal))
                {
                    hasMarkers = true;
                    string rest = line.Substring(Marker.Length);
                    int q = rest.IndexOf('?');
                    kind = q >= 0 ? rest.Substring(0, q) : rest;
                    if (kind == "content") { content = new List<string>(); context = new List<string>(); }
                    continue;
                }
                if (kind == "content") content.Add(line);
                else if (kind == "context") context.Add(line);
            }
            StoredMessage m = new StoredMessage();
            if (!hasMarkers) { m.Content = text; return m; }
            m.HasMarkers = true;
            m.Content = string.Join("\n", content.ToArray());
            m.Context = string.Join("\n", context.ToArray());
            return m;
        }

        /// <summary>Assistant turn as the model should see it: the program text only.</summary>
        public static string AssistantForModel(string stored) { return ParseStored(stored).Content; }

        /// <summary>User turn as the model should see it.</summary>
        public static string UserForModel(string stored)
        {
            StoredMessage p = ParseStored(stored);
            if (p.Context != "") return p.Content + "\ncontext and form values = " + p.Context;
            return p.Content;
        }

        /// <summary>Build the messages array: system prompt, then turns [{role, content}] in order.</summary>
        public static List<object> Build(string systemPrompt, List<object> turns)
        {
            List<object> o = new List<object>();
            o.Add(new OMap().Put("role", "system").Put("content", systemPrompt));
            foreach (object t in turns)
            {
                OMap tm = t as OMap ?? new OMap();
                string role = tm.Get("role") == null ? "user" : Ecma.ToJsString(tm.Get("role"));
                string content = tm.Get("content") == null ? "" : Ecma.ToJsString(tm.Get("content"));
                o.Add(new OMap().Put("role", role).Put("content", role == "assistant" ? AssistantForModel(content) : UserForModel(content)));
            }
            return o;
        }
    }
}
