// A tiny OpenAI-compatible chat server on a loopback port for the end-to-end streaming test.
// Each request pops the next canned reply and streams it as SSE in small chunks.
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using OpenUI.Core;

namespace OpenUI.Tests
{
    public sealed class FakeLlm : IDisposable
    {
        private readonly HttpListener _listener = new HttpListener();
        private readonly Thread _thread;
        public readonly int Port;
        public readonly List<string> Bodies = new List<string>();
        public readonly List<string> AuthHeaders = new List<string>();
        public readonly Queue<string> Replies = new Queue<string>();
        /// <summary>Verbatim event-stream bodies (HTTP 200), served before the normal replies.</summary>
        public readonly Queue<string> RawReplies = new Queue<string>();
        public int ChunkSize = 9;
        public int DelayMs = 2;

        public FakeLlm()
        {
            TcpListener probe = new TcpListener(IPAddress.Loopback, 0);
            probe.Start();
            Port = ((IPEndPoint)probe.LocalEndpoint).Port;
            probe.Stop();
            _listener.Prefixes.Add("http://127.0.0.1:" + Port + "/");
            _listener.Start();
            _thread = new Thread(Loop);
            _thread.IsBackground = true;
            _thread.Start();
        }

        public string BaseUrl { get { return "http://127.0.0.1:" + Port + "/v1"; } }

        private void Loop()
        {
            while (_listener.IsListening)
            {
                HttpListenerContext c;
                try { c = _listener.GetContext(); } catch (Exception) { return; }
                try { Handle(c); } catch (Exception) { try { c.Response.Abort(); } catch (Exception) { } }
            }
        }

        private void Handle(HttpListenerContext c)
        {
            string body;
            using (StreamReader r = new StreamReader(c.Request.InputStream, Encoding.UTF8)) body = r.ReadToEnd();
            lock (Bodies) { Bodies.Add(body); AuthHeaders.Add(c.Request.Headers["Authorization"] ?? ""); }
            string raw = null;
            lock (RawReplies) if (RawReplies.Count > 0) raw = RawReplies.Dequeue();
            if (raw != null)
            {
                byte[] rb = Encoding.UTF8.GetBytes(raw);
                c.Response.ContentType = "text/event-stream";
                c.Response.ContentLength64 = rb.Length;
                c.Response.OutputStream.Write(rb, 0, rb.Length);
                c.Response.OutputStream.Close();
                return;
            }
            string reply;
            lock (Replies) reply = Replies.Count > 0 ? Replies.Dequeue() : "root = TextContent(\"no reply queued\")";
            c.Response.ContentType = "text/event-stream";
            c.Response.SendChunked = true;
            Stream o = c.Response.OutputStream;
            for (int i = 0; i < reply.Length; i += ChunkSize)
            {
                string piece = reply.Substring(i, Math.Min(ChunkSize, reply.Length - i));
                string json = "{\"choices\":[{\"delta\":{\"content\":" + Json.Stringify(piece) + "}}]}";
                byte[] b = Encoding.UTF8.GetBytes("data: " + json + "\n\n");
                o.Write(b, 0, b.Length);
                o.Flush();
                if (DelayMs > 0) Thread.Sleep(DelayMs);
            }
            byte[] d = Encoding.UTF8.GetBytes("data: [DONE]\n\n");
            o.Write(d, 0, d.Length);
            o.Close();
        }

        public void Dispose() { try { _listener.Stop(); _listener.Close(); } catch (Exception) { } }
    }
}
