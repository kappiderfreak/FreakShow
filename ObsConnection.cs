// OBS-WebSocket-5-Client und FSV2-Medienrelay fuer den Zwei-PC-Betrieb (.NET Framework 4.8, C# 5).
// Passwort und Upstream-Token liegen nur im Arbeitsspeicher; Status, Ausnahmen und URLs enthalten keine Geheimnisse.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace FreakShowObs
{
    internal static class Clock
    {
        private static readonly Stopwatch Watch = Stopwatch.StartNew();

        public static long Now
        {
            get { return Watch.ElapsedMilliseconds; }
        }
    }

    internal sealed class ObsSettings
    {
        public bool Enabled;
        public string Host = "";
        public int Port = 4455;
        public bool Secure;
        public int MediaPort = 18084;
        public bool Lan;
        public int Fps = 60;
        public int Quality = 95;
        public int MaxWidth = 3840;
        public int MaxHeight = 2160;

        public ObsSettings Clone()
        {
            return (ObsSettings)MemberwiseClone();
        }

        public Dictionary<string, object> ToPublic()
        {
            Dictionary<string, object> d = new Dictionary<string, object>();
            d["enabled"] = Enabled;
            d["host"] = Host;
            d["port"] = Port;
            d["secure"] = Secure;
            d["mediaPort"] = MediaPort;
            d["lan"] = Lan;
            d["fps"] = Fps;
            d["quality"] = Quality;
            d["maxWidth"] = MaxWidth;
            d["maxHeight"] = MaxHeight;
            return d;
        }
    }

    internal sealed class TransportInfo
    {
        public readonly string Token;
        public readonly string Host;
        public readonly int Port;

        public TransportInfo(string token, string host, int port)
        {
            Token = token;
            Host = host;
            Port = port;
        }
    }

    internal sealed class SceneInfo
    {
        public readonly string Uuid;
        public readonly string Name;

        public SceneInfo(string uuid, string name)
        {
            Uuid = uuid;
            Name = name;
        }
    }

    internal sealed class Fsv2Header
    {
        public uint Flags;
        public uint Width;
        public uint Height;
        public uint JpegLength;
        public uint AlphaLength;
        public uint Sequence;
        public ulong CaptureNs;
        public ulong Epoch;
        public uint FpsNumerator;
        public uint FpsDenominator;
        public uint Quality;

        public long PayloadLength
        {
            get { return (long)JpegLength + (long)AlphaLength; }
        }
    }

    // Strikte FSV2-Pruefung: alle Grenzen werden vor jeder Allokation erzwungen.
    internal static class Fsv2
    {
        public const int HeaderSize = 64;
        public const uint MaxWidth = 3840;
        public const uint MaxHeight = 2160;
        public const uint MaxPixels = 8294400;
        public const uint MaxJpegBytes = 32u * 1024u * 1024u;
        public const uint MaxAlphaBytes = 9u * 1024u * 1024u;

        private static uint U16(byte[] b, int o)
        {
            return (uint)(b[o] | (b[o + 1] << 8));
        }

        private static uint U32(byte[] b, int o)
        {
            return (uint)b[o] | ((uint)b[o + 1] << 8) | ((uint)b[o + 2] << 16) | ((uint)b[o + 3] << 24);
        }

        private static ulong U64(byte[] b, int o)
        {
            return (ulong)U32(b, o) | ((ulong)U32(b, o + 4) << 32);
        }

        public static bool TryParse(byte[] b, out Fsv2Header header, out string reason)
        {
            header = null;
            reason = null;
            if (b == null || b.Length < HeaderSize) { reason = "short"; return false; }
            if (b[0] != (byte)'F' || b[1] != (byte)'S' || b[2] != (byte)'V' || b[3] != (byte)'2') { reason = "magic"; return false; }
            if (U16(b, 4) != 2) { reason = "version"; return false; }
            if (U16(b, 6) != HeaderSize) { reason = "headersize"; return false; }
            Fsv2Header h = new Fsv2Header();
            h.Flags = U32(b, 8);
            h.Width = U32(b, 12);
            h.Height = U32(b, 16);
            h.JpegLength = U32(b, 20);
            h.AlphaLength = U32(b, 24);
            h.Sequence = U32(b, 28);
            h.CaptureNs = U64(b, 32);
            h.Epoch = U64(b, 40);
            h.FpsNumerator = U32(b, 48);
            h.FpsDenominator = U32(b, 52);
            h.Quality = U32(b, 56);
            if ((h.Flags & ~1u) != 0) { reason = "flags"; return false; }
            if (h.Width < 1 || h.Width > MaxWidth || h.Height < 1 || h.Height > MaxHeight) { reason = "size"; return false; }
            if ((ulong)h.Width * (ulong)h.Height > MaxPixels) { reason = "pixels"; return false; }
            if (h.JpegLength < 1 || h.JpegLength > MaxJpegBytes) { reason = "jpeg"; return false; }
            if (h.AlphaLength > MaxAlphaBytes) { reason = "alpha"; return false; }
            if ((h.Flags & 1u) == 0 && h.AlphaLength != 0) { reason = "alphaflag"; return false; }
            if ((h.Flags & 1u) != 0 && h.AlphaLength == 0) { reason = "alphaflag"; return false; }
            if (h.FpsNumerator < 1 || h.FpsNumerator > 240 || h.FpsDenominator != 1) { reason = "fps"; return false; }
            if (h.Quality < 1 || h.Quality > 100) { reason = "quality"; return false; }
            if (U32(b, 60) != 0) { reason = "reserved"; return false; }
            header = h;
            return true;
        }
    }

    internal sealed class HeaderTooLargeException : Exception
    {
    }

    // Gepufferter Socket-Leser mit Deadline; wartet per Poll, damit Abbruch und Timeouts ohne Exceptions greifen.
    internal sealed class SocketReader
    {
        private readonly Socket socket;
        private readonly byte[] buf = new byte[16384];
        private int pos;
        private int len;

        public SocketReader(Socket socket)
        {
            this.socket = socket;
        }

        private void WaitReadable(long deadline, Func<bool> abort)
        {
            while (true)
            {
                if (abort != null && abort()) throw new OperationCanceledException();
                long remaining = deadline - Clock.Now;
                if (remaining <= 0) throw new TimeoutException();
                int wait = (int)Math.Min(remaining, 250L);
                if (socket.Poll(wait * 1000, SelectMode.SelectRead)) return;
            }
        }

        private void Fill(long deadline, Func<bool> abort)
        {
            WaitReadable(deadline, abort);
            int got = socket.Receive(buf, 0, buf.Length, SocketFlags.None);
            if (got <= 0) throw new EndOfStreamException();
            pos = 0;
            len = got;
        }

        // Liest bis einschliesslich CRLFCRLF, ohne dahinter liegende Bytes zu verbrauchen.
        public byte[] ReadHead(int max, long deadline, Func<bool> abort, out int length)
        {
            byte[] head = new byte[max];
            int n = 0;
            while (true)
            {
                if (pos >= len) Fill(deadline, abort);
                byte b = buf[pos++];
                if (n >= max) throw new HeaderTooLargeException();
                head[n++] = b;
                if (n >= 4 && head[n - 1] == 10 && head[n - 2] == 13 && head[n - 3] == 10 && head[n - 4] == 13)
                {
                    length = n;
                    return head;
                }
            }
        }

        public void ReadExact(byte[] dst, int offset, int count, long deadline, Func<bool> abort)
        {
            while (count > 0)
            {
                if (pos < len)
                {
                    int n = Math.Min(count, len - pos);
                    Buffer.BlockCopy(buf, pos, dst, offset, n);
                    pos += n;
                    offset += n;
                    count -= n;
                    continue;
                }
                WaitReadable(deadline, abort);
                int got;
                if (count >= buf.Length)
                {
                    got = socket.Receive(dst, offset, count, SocketFlags.None);
                    if (got <= 0) throw new EndOfStreamException();
                    offset += got;
                    count -= got;
                }
                else
                {
                    got = socket.Receive(buf, 0, buf.Length, SocketFlags.None);
                    if (got <= 0) throw new EndOfStreamException();
                    pos = 0;
                    len = got;
                }
            }
        }
    }

    internal sealed class HttpRequestHead
    {
        public string Method;
        public string Target;
        public string Origin;
        public string Authorization;
    }

    // Ein gemeinsamer Upstream pro Szene: liest FSV2-Pakete von OBS und haelt nur das neueste Paket vor.
    internal sealed class SceneUpstream
    {
        private const int ConnectTimeoutMs = 5000;
        private const int ResponseTimeoutMs = 5000;
        private const int FrameWaitMs = 15000;
        private const int FrameBodyMs = 20000;

        public readonly string Uuid;
        public readonly TransportInfo Transport;
        public readonly int Generation;

        private readonly Connection owner;
        private readonly RelayServer relay;
        private readonly object gate = new object();
        private Thread thread;
        private Socket sock;
        private byte[] frame;
        private long version;
        private int attached;
        private long idleSince;
        private int status; // 0 verbindet, 1 gestartet, 2 fehlgeschlagen
        private bool dead;
        private bool haveLast;
        private ulong lastEpoch;
        private uint lastSequence;

        public SceneUpstream(Connection owner, RelayServer relay, string uuid, TransportInfo transport, int generation)
        {
            this.owner = owner;
            this.relay = relay;
            Uuid = uuid;
            Transport = transport;
            Generation = generation;
            idleSince = Clock.Now;
        }

        public Thread Thread
        {
            get { return thread; }
        }

        public bool IsDead
        {
            get { lock (gate) { return dead; } }
        }

        public void Start()
        {
            Thread t = new Thread(Run, 512 * 1024);
            t.IsBackground = true;
            t.Name = "FreakShowObsUpstream";
            thread = t;
            t.Start();
        }

        public bool TryAttach()
        {
            lock (gate)
            {
                if (dead) return false;
                attached++;
                return true;
            }
        }

        public void Detach()
        {
            lock (gate)
            {
                if (attached > 0) attached--;
                if (attached == 0) idleSince = Clock.Now;
            }
        }

        public void Stop()
        {
            Socket s;
            lock (gate)
            {
                dead = true;
                s = sock;
                Monitor.PulseAll(gate);
            }
            CloseQuietly(s);
        }

        // Wartet auf ein neueres Paket als lastVersion; haelt dabei nur das eigene Gate (nie ein globales Lock).
        public bool WaitFrame(long lastVersion, int timeoutMs, out byte[] result, out long resultVersion)
        {
            lock (gate)
            {
                if (version <= lastVersion && !dead) Monitor.Wait(gate, timeoutMs);
                if (version > lastVersion && frame != null)
                {
                    result = frame;
                    resultVersion = version;
                    return true;
                }
            }
            result = null;
            resultVersion = lastVersion;
            return false;
        }

        // true = Verbindung zu OBS steht und Antwortkopf war gueltig.
        public bool WaitStarted(int timeoutMs, Func<bool> abort)
        {
            long end = Clock.Now + timeoutMs;
            lock (gate)
            {
                while (status == 0 && !dead)
                {
                    long remaining = end - Clock.Now;
                    if (remaining <= 0) return false;
                    Monitor.Wait(gate, (int)Math.Min(remaining, 200L));
                    if (abort != null && abort()) return false;
                }
                return status == 1 && !dead;
            }
        }

        private bool CheckIdleAndRetire()
        {
            lock (gate)
            {
                if (dead) return true;
                if (attached == 0 && Clock.Now - idleSince >= RelayServer.UpstreamIdleMs)
                {
                    dead = true;
                    Monitor.PulseAll(gate);
                    return true;
                }
                return false;
            }
        }

        private bool ShouldStop()
        {
            if (owner.Generation != Generation) return true;
            return CheckIdleAndRetire();
        }

        private void SetStatus(int value)
        {
            lock (gate)
            {
                status = value;
                Monitor.PulseAll(gate);
            }
        }

        private void Publish(byte[] data)
        {
            lock (gate)
            {
                if (dead) return;
                frame = data;
                version++;
                Monitor.PulseAll(gate);
            }
        }

        private static void CloseQuietly(Socket s)
        {
            if (s == null) return;
            try { s.Close(); }
            catch (Exception) { }
        }

        private Socket ConnectUpstream()
        {
            IPAddress[] addresses = Dns.GetHostAddresses(Transport.Host);
            List<IPAddress> ordered = new List<IPAddress>();
            for (int i = 0; i < addresses.Length; i++)
                if (addresses[i].AddressFamily == AddressFamily.InterNetwork) ordered.Add(addresses[i]);
            for (int i = 0; i < addresses.Length; i++)
                if (addresses[i].AddressFamily == AddressFamily.InterNetworkV6) ordered.Add(addresses[i]);
            long end = Clock.Now + ConnectTimeoutMs;
            for (int i = 0; i < ordered.Count && i < 4; i++)
            {
                long remaining = end - Clock.Now;
                if (remaining <= 0) break;
                Socket s = new Socket(ordered[i].AddressFamily, SocketType.Stream, ProtocolType.Tcp);
                lock (gate)
                {
                    if (dead)
                    {
                        CloseQuietly(s);
                        throw new OperationCanceledException();
                    }
                    sock = s;
                }
                try
                {
                    s.NoDelay = true;
                    s.SendTimeout = RelayServer.SendTimeoutMs;
                    IAsyncResult ar = s.BeginConnect(ordered[i], Transport.Port, null, null);
                    if (ar.AsyncWaitHandle.WaitOne((int)remaining))
                    {
                        s.EndConnect(ar);
                        return s;
                    }
                }
                catch (Exception)
                {
                }
                CloseQuietly(s);
                lock (gate)
                {
                    if (sock == s) sock = null;
                }
            }
            throw new IOException();
        }

        private void SendRequest(Socket s)
        {
            string host = Transport.Host.IndexOf(':') >= 0 ? "[" + Transport.Host + "]" : Transport.Host;
            string request = "GET /stream/" + Uuid + " HTTP/1.1\r\n"
                + "Host: " + host + ":" + Transport.Port.ToString(CultureInfo.InvariantCulture) + "\r\n"
                + "Authorization: Bearer " + Transport.Token + "\r\n"
                + "Accept: application/x-freakshow-frames\r\n"
                + "Cache-Control: no-store\r\n"
                + "Connection: close\r\n\r\n";
            RelayServer.SendAll(s, Encoding.ASCII.GetBytes(request));
        }

        // Kein Redirect, kein Proxy: nur 200 mit passendem Content-Type und ohne Transfer-Encoding wird akzeptiert.
        private static void CheckResponseHead(byte[] head, int length)
        {
            string text = Encoding.ASCII.GetString(head, 0, length);
            string[] lines = text.Split(new string[] { "\r\n" }, StringSplitOptions.None);
            string[] first = lines[0].Split(' ');
            if (first.Length < 2 || !first[0].StartsWith("HTTP/1.", StringComparison.Ordinal) || first[1] != "200")
                throw new InvalidDataException();
            bool typeOk = false;
            for (int i = 1; i < lines.Length; i++)
            {
                int colon = lines[i].IndexOf(':');
                if (colon <= 0) continue;
                string name = lines[i].Substring(0, colon).Trim().ToLowerInvariant();
                string value = lines[i].Substring(colon + 1).Trim();
                if (name == "content-type" && value.ToLowerInvariant().StartsWith("application/x-freakshow-frames", StringComparison.Ordinal)) typeOk = true;
                if (name == "transfer-encoding") throw new InvalidDataException();
            }
            if (!typeOk) throw new InvalidDataException();
        }

        // Verwirft Pakete mit kleinerer Epoche oder nicht wachsender Sequenz.
        private bool IsFresh(Fsv2Header h)
        {
            if (haveLast)
            {
                if (h.Epoch < lastEpoch) return false;
                if (h.Epoch == lastEpoch && (int)(h.Sequence - lastSequence) <= 0) return false;
            }
            haveLast = true;
            lastEpoch = h.Epoch;
            lastSequence = h.Sequence;
            return true;
        }

        private void Run()
        {
            try
            {
                Socket s = ConnectUpstream();
                SocketReader reader = new SocketReader(s);
                SendRequest(s);
                int headLength;
                byte[] head = reader.ReadHead(RelayServer.MaxHeaderBytes, Clock.Now + ResponseTimeoutMs, ShouldStop, out headLength);
                CheckResponseHead(head, headLength);
                SetStatus(1);
                byte[] hdr = new byte[Fsv2.HeaderSize];
                Func<bool> abort = ShouldStop;
                while (true)
                {
                    reader.ReadExact(hdr, 0, hdr.Length, Clock.Now + FrameWaitMs, abort);
                    Fsv2Header h;
                    string reason;
                    if (!Fsv2.TryParse(hdr, out h, out reason)) throw new InvalidDataException();
                    byte[] data = new byte[Fsv2.HeaderSize + (int)h.PayloadLength];
                    Buffer.BlockCopy(hdr, 0, data, 0, Fsv2.HeaderSize);
                    reader.ReadExact(data, Fsv2.HeaderSize, (int)h.PayloadLength, Clock.Now + FrameBodyMs, abort);
                    if (owner.Generation != Generation) break;
                    if (!IsFresh(h)) continue;
                    Publish(data);
                }
            }
            catch (Exception)
            {
            }
            finally
            {
                Socket s;
                lock (gate)
                {
                    dead = true;
                    if (status == 0) status = 2;
                    s = sock;
                    Monitor.PulseAll(gate);
                }
                CloseQuietly(s);
                relay.OnUpstreamEnded(this);
            }
        }
    }

    internal sealed class RelayClient
    {
        public Socket Socket;
        public Thread Thread;
        public volatile bool Stopped;
        public bool Streaming;
        public SceneUpstream Upstream;
        public readonly int Generation;
        private readonly Connection owner;

        public RelayClient(Connection owner, Socket socket)
        {
            this.owner = owner;
            Socket = socket;
            Generation = owner.Generation;
        }

        public bool IsStopped()
        {
            return Stopped || owner.Generation != Generation;
        }
    }

    // Eigener TcpListener (kein HttpListener/URLACL). Aufnahme von Verbindungen wird VOR dem Thread-Start begrenzt.
    internal sealed class RelayServer
    {
        internal const int MaxViewers = 8;
        internal const int MaxConnections = 16;
        internal const int MaxUpstreams = 4;
        internal const int MaxHeaderBytes = 8192;
        internal const int HeaderTimeoutMs = 3000;
        internal const int SendTimeoutMs = 1500;
        internal const int UpstreamIdleMs = 5000;
        private const int UpstreamStartWaitMs = 7000;

        private static readonly Regex ScenePath = new Regex("^/stream/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\\z", RegexOptions.CultureInvariant);

        private readonly Connection owner;
        private readonly int port;
        private readonly object sync = new object();
        private readonly List<RelayClient> clients = new List<RelayClient>();
        private readonly Dictionary<string, SceneUpstream> upstreams = new Dictionary<string, SceneUpstream>(StringComparer.Ordinal);
        private TcpListener listener;
        private Thread acceptThread;
        private bool stopped;
        private int viewers;
        private volatile bool listening;

        public RelayServer(Connection owner, int port)
        {
            this.owner = owner;
            this.port = port;
        }

        public bool IsListening
        {
            get { return listening; }
        }

        public bool Start()
        {
            lock (sync)
            {
                if (stopped) return false;
                if (listener != null) return true;
                TcpListener l = null;
                try
                {
                    l = new TcpListener(Socket.OSSupportsIPv6 ? IPAddress.IPv6Any : IPAddress.Any, port);
                    if (Socket.OSSupportsIPv6) l.Server.DualMode = true;
                    l.ExclusiveAddressUse = true;
                    l.Start(16);
                }
                catch (Exception)
                {
                    if (l != null)
                    {
                        try { l.Stop(); }
                        catch (Exception) { }
                    }
                    return false;
                }
                listener = l;
                Thread t = new Thread(AcceptLoop, 256 * 1024);
                t.IsBackground = true;
                t.Name = "FreakShowObsRelay";
                acceptThread = t;
                listening = true;
                t.Start(l);
                return true;
            }
        }

        public void Shutdown()
        {
            TcpListener l;
            RelayClient[] cs;
            SceneUpstream[] ups;
            Thread at;
            lock (sync)
            {
                stopped = true;
                listening = false;
                l = listener;
                listener = null;
                at = acceptThread;
                acceptThread = null;
                cs = clients.ToArray();
                ups = new SceneUpstream[upstreams.Count];
                upstreams.Values.CopyTo(ups, 0);
                upstreams.Clear();
            }
            if (l != null)
            {
                try { l.Stop(); }
                catch (Exception) { }
            }
            for (int i = 0; i < cs.Length; i++)
            {
                cs[i].Stopped = true;
                try { cs[i].Socket.Close(); }
                catch (Exception) { }
            }
            for (int i = 0; i < ups.Length; i++) ups[i].Stop();

            long end = Clock.Now + 2000;
            JoinBounded(at, end);
            for (int i = 0; i < cs.Length; i++) JoinBounded(cs[i].Thread, end);
            for (int i = 0; i < ups.Length; i++) JoinBounded(ups[i].Thread, end);
        }

        private static void JoinBounded(Thread t, long end)
        {
            if (t == null || t == Thread.CurrentThread) return;
            long remaining = end - Clock.Now;
            if (remaining < 1) remaining = 1;
            try { t.Join((int)remaining); }
            catch (Exception) { }
        }

        // Beendet Upstreams, die zu einem veralteten Transport gehoeren (neues ConfigureTransport).
        public void RetireUpstreamsExcept(TransportInfo keep)
        {
            List<SceneUpstream> old = new List<SceneUpstream>();
            lock (sync)
            {
                foreach (KeyValuePair<string, SceneUpstream> kv in upstreams)
                    if (kv.Value.Transport != keep) old.Add(kv.Value);
                for (int i = 0; i < old.Count; i++) upstreams.Remove(old[i].Uuid);
            }
            for (int i = 0; i < old.Count; i++) old[i].Stop();
        }

        public void OnUpstreamEnded(SceneUpstream up)
        {
            lock (sync)
            {
                SceneUpstream cur;
                if (upstreams.TryGetValue(up.Uuid, out cur) && cur == up) upstreams.Remove(up.Uuid);
            }
        }

        private void AcceptLoop(object arg)
        {
            TcpListener l = (TcpListener)arg;
            while (true)
            {
                Socket sock;
                try { sock = l.AcceptSocket(); }
                catch (Exception) { break; }

                RelayClient c = null;
                lock (sync)
                {
                    if (stopped || listener != l)
                    {
                        CloseQuietly(sock);
                        break;
                    }
                    if (clients.Count < MaxConnections)
                    {
                        c = new RelayClient(owner, sock);
                        clients.Add(c);
                    }
                }
                if (c == null)
                {
                    CloseQuietly(sock);
                    continue;
                }
                try
                {
                    Thread t = new Thread(HandleClient, 512 * 1024);
                    t.IsBackground = true;
                    t.Name = "FreakShowObsViewer";
                    c.Thread = t;
                    t.Start(c);
                }
                catch (Exception)
                {
                    lock (sync) { clients.Remove(c); }
                    CloseQuietly(sock);
                }
            }
        }

        private static void CloseQuietly(Socket s)
        {
            if (s == null) return;
            try { s.Close(); }
            catch (Exception) { }
        }

        private void HandleClient(object arg)
        {
            RelayClient c = (RelayClient)arg;
            try
            {
                Serve(c);
            }
            catch (Exception)
            {
            }
            finally
            {
                SceneUpstream u = c.Upstream;
                if (u != null) u.Detach();
                lock (sync)
                {
                    if (c.Streaming)
                    {
                        c.Streaming = false;
                        viewers--;
                    }
                    clients.Remove(c);
                }
                CloseQuietly(c.Socket);
            }
        }

        private void Serve(RelayClient c)
        {
            Socket sock = c.Socket;
            IPEndPoint ep = sock.RemoteEndPoint as IPEndPoint;
            if (ep == null) return;
            string peer = Connection.NormalizePeer(ep.Address);
            sock.NoDelay = true;
            sock.SendTimeout = SendTimeoutMs;

            SocketReader reader = new SocketReader(sock);
            byte[] head;
            int headLength;
            try
            {
                head = reader.ReadHead(MaxHeaderBytes, Clock.Now + HeaderTimeoutMs, c.IsStopped, out headLength);
            }
            catch (HeaderTooLargeException)
            {
                WriteStatus(sock, 431, null, null);
                return;
            }

            HttpRequestHead req;
            int parse = ParseRequestHead(head, headLength, out req);
            if (parse != 0)
            {
                WriteStatus(sock, parse, null, null);
                return;
            }
            string uuid = ParseStreamPath(req.Target);
            if (uuid == null)
            {
                WriteStatus(sock, 404, null, null);
                return;
            }
            string origin = Connection.NormalizeOrigin(req.Origin);

            if (String.Equals(req.Method, "OPTIONS", StringComparison.Ordinal))
            {
                if (origin == null || !owner.HasIssued(uuid, origin, peer))
                {
                    WriteStatus(sock, 401, null, null);
                    return;
                }
                WriteStatus(sock, 204, origin, "Access-Control-Allow-Methods: GET, OPTIONS\r\nAccess-Control-Allow-Headers: Authorization\r\n");
                return;
            }
            if (!String.Equals(req.Method, "GET", StringComparison.Ordinal))
            {
                WriteStatus(sock, 405, null, "Allow: GET, OPTIONS\r\n");
                return;
            }

            string token = ParseBearer(req.Authorization);
            TransportInfo transport;
            if (origin == null || token == null) { WriteStatus(sock, 401, null, null); return; }
            int auth = owner.ValidateStream(token, uuid, origin, peer, out transport);
            if (auth == 401) { WriteStatus(sock, 401, null, null); return; }
            if (auth != 0) { WriteStatus(sock, auth, origin, null); return; }

            lock (sync)
            {
                if (stopped || viewers >= MaxViewers) auth = 503;
                else
                {
                    viewers++;
                    c.Streaming = true;
                }
            }
            if (auth != 0) { WriteStatus(sock, 503, origin, null); return; }

            SceneUpstream up = AcquireUpstream(uuid, transport, c.Generation);
            if (up == null) { WriteStatus(sock, 503, origin, null); return; }
            c.Upstream = up;
            if (!up.WaitStarted(UpstreamStartWaitMs, c.IsStopped)) { WriteStatus(sock, 503, origin, null); return; }

            Pump(c, up, origin);
        }

        private SceneUpstream AcquireUpstream(string uuid, TransportInfo transport, int generation)
        {
            lock (sync)
            {
                if (stopped) return null;
                if (!owner.IsCurrentTransport(transport)) return null;
                SceneUpstream cur;
                if (upstreams.TryGetValue(uuid, out cur))
                {
                    if (cur.Transport == transport && cur.TryAttach()) return cur;
                    upstreams.Remove(uuid);
                    cur.Stop();
                }
                List<string> deadKeys = new List<string>();
                foreach (KeyValuePair<string, SceneUpstream> kv in upstreams)
                    if (kv.Value.IsDead) deadKeys.Add(kv.Key);
                for (int i = 0; i < deadKeys.Count; i++) upstreams.Remove(deadKeys[i]);
                if (upstreams.Count >= MaxUpstreams) return null;
                SceneUpstream up = new SceneUpstream(owner, this, uuid, transport, generation);
                up.TryAttach();
                upstreams[uuid] = up;
                try
                {
                    up.Start();
                }
                catch (Exception)
                {
                    upstreams.Remove(uuid);
                    up.Stop();
                    return null;
                }
                return up;
            }
        }

        private static void Pump(RelayClient c, SceneUpstream up, string origin)
        {
            Socket sock = c.Socket;
            string head = "HTTP/1.1 200 OK\r\n"
                + "Content-Type: application/x-freakshow-frames\r\n"
                + "Cache-Control: no-store\r\n"
                + "Connection: close\r\n"
                + "X-Content-Type-Options: nosniff\r\n"
                + "Access-Control-Allow-Origin: " + origin + "\r\n"
                + "Vary: Origin\r\n\r\n";
            SendAll(sock, Encoding.ASCII.GetBytes(head));
            long lastVersion = 0;
            byte[] drain = new byte[256];
            while (!c.IsStopped())
            {
                byte[] data;
                long v;
                if (up.WaitFrame(lastVersion, 500, out data, out v))
                {
                    lastVersion = v;
                    SendAll(sock, data);
                    continue;
                }
                if (up.IsDead) break;
                if (sock.Poll(0, SelectMode.SelectRead))
                {
                    if (sock.Available == 0) break;
                    sock.Receive(drain, 0, drain.Length, SocketFlags.None);
                }
            }
        }

        internal static void SendAll(Socket s, byte[] data)
        {
            long deadline = Clock.Now + 5000;
            int offset = 0;
            int count = data.Length;
            while (count > 0)
            {
                if (Clock.Now >= deadline) throw new IOException();
                int n = s.Send(data, offset, Math.Min(count, 65536), SocketFlags.None);
                if (n <= 0) throw new IOException();
                offset += n;
                count -= n;
            }
        }

        private static string Reason(int status)
        {
            switch (status)
            {
                case 200: return "OK";
                case 204: return "No Content";
                case 400: return "Bad Request";
                case 401: return "Unauthorized";
                case 404: return "Not Found";
                case 405: return "Method Not Allowed";
                case 431: return "Request Header Fields Too Large";
                default: return "Service Unavailable";
            }
        }

        // allowOrigin ist ausschliesslich ein bereits normalisierter, zu einem ausgegebenen Token passender Origin.
        private static void WriteStatus(Socket sock, int status, string allowOrigin, string extra)
        {
            StringBuilder sb = new StringBuilder();
            sb.Append("HTTP/1.1 ").Append(status.ToString(CultureInfo.InvariantCulture)).Append(' ').Append(Reason(status)).Append("\r\n");
            if (status != 204) sb.Append("Content-Length: 0\r\n");
            sb.Append("Cache-Control: no-store\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n");
            if (allowOrigin != null) sb.Append("Access-Control-Allow-Origin: ").Append(allowOrigin).Append("\r\nVary: Origin\r\n");
            if (extra != null) sb.Append(extra);
            sb.Append("\r\n");
            try { SendAll(sock, Encoding.ASCII.GetBytes(sb.ToString())); }
            catch (Exception) { }
        }

        internal static string ParseStreamPath(string target)
        {
            if (target == null) return null;
            Match m = ScenePath.Match(target);
            return m.Success ? m.Groups[1].Value.ToLowerInvariant() : null;
        }

        // Nur "Bearer <64 Kleinbuchstaben-Hex>"; alles andere ist kein gueltiges Token.
        internal static string ParseBearer(string value)
        {
            if (value == null || value.Length != 7 + 64) return null;
            if (!value.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase)) return null;
            string token = value.Substring(7);
            for (int i = 0; i < token.Length; i++)
            {
                char ch = token[i];
                if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) return null;
            }
            return token;
        }

        // Rueckgabe 0 = ok, sonst HTTP-Status. Unzulaessige Bytes, Header-Folding und doppelte Origin/Authorization werden abgelehnt.
        internal static int ParseRequestHead(byte[] data, int length, out HttpRequestHead request)
        {
            request = null;
            if (data == null || length < 4) return 400;
            for (int i = 0; i < length; i++)
            {
                byte b = data[i];
                if (b == 13 || b == 10 || b == 9) continue;
                if (b < 32 || b > 126) return 400;
            }
            string text = Encoding.ASCII.GetString(data, 0, length);
            if (!text.EndsWith("\r\n\r\n", StringComparison.Ordinal)) return 400;
            string[] lines = text.Substring(0, text.Length - 4).Split(new string[] { "\r\n" }, StringSplitOptions.None);
            if (lines.Length > 64) return 431;
            for (int i = 0; i < lines.Length; i++)
                if (lines[i].IndexOf('\r') >= 0 || lines[i].IndexOf('\n') >= 0) return 400;
            string[] parts = lines[0].Split(' ');
            if (parts.Length != 3 || parts[0].Length == 0 || parts[1].Length == 0) return 400;
            if (parts[2] != "HTTP/1.1" && parts[2] != "HTTP/1.0") return 400;
            HttpRequestHead r = new HttpRequestHead();
            r.Method = parts[0];
            r.Target = parts[1];
            for (int i = 1; i < lines.Length; i++)
            {
                string line = lines[i];
                if (line.Length == 0 || line[0] == ' ' || line[0] == '\t') return 400;
                int colon = line.IndexOf(':');
                if (colon <= 0) return 400;
                string name = line.Substring(0, colon);
                for (int k = 0; k < name.Length; k++)
                {
                    char ch = name[k];
                    if (!((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == '-' || ch == '_')) return 400;
                }
                string value = line.Substring(colon + 1).Trim(' ', '\t');
                string lower = name.ToLowerInvariant();
                if (lower == "origin")
                {
                    if (r.Origin != null) return 400;
                    r.Origin = value;
                }
                else if (lower == "authorization")
                {
                    if (r.Authorization != null) return 400;
                    r.Authorization = value;
                }
            }
            request = r;
            return 0;
        }
    }

    public sealed class Connection : IDisposable
    {
        private const string ErrSettings = "Ungültige OBS-Einstellungen.";
        private const string ErrSessionInput = "Ungültige Sitzungsanfrage.";
        private const string ErrNotConfigured = "OBS ist nicht eingerichtet.";
        private const string ErrNotReady = "OBS ist nicht bereit.";
        private const string ErrSceneUnknown = "Szene nicht gefunden.";
        private const string ErrUnreachable = "OBS ist nicht erreichbar. Adresse, Port und Zertifikat prüfen.";
        private const string ErrAuth = "Anmeldung bei OBS fehlgeschlagen. Passwort prüfen.";
        private const string ErrClosed = "Die Verbindung zu OBS wurde getrennt.";
        private const string ErrProtocol = "OBS hat eine unerwartete Antwort gesendet.";
        private const string ErrTimeout = "OBS hat nicht rechtzeitig geantwortet.";
        private const string ErrScenes = "Die Szenenliste konnte nicht gelesen werden.";
        private const string ErrPluginMissing = "Das FreakShow-OBS-Plugin (Protokoll 2) wurde in OBS nicht gefunden.";
        private const string ErrPluginRefused = "Das FreakShow-OBS-Plugin konnte die Medienübertragung nicht starten.";
        private const string ErrRelay = "Der lokale Medien-Relay-Port ist nicht verfügbar.";

        internal const int MaxMessageBytes = 1048576;
        internal const int TokenLifetimeMs = 60000;
        private const int MaxTokens = 64;
        private const int MaxPending = 8;
        private const int MaxScenes = 1000;
        private const int MaxPasswordLength = 4096;
        private const int RequestTimeoutMs = 10000;
        private const int HandshakeTimeoutMs = 10000;
        private const int ConnectTimeoutMs = 10000;
        private const int SendTimeoutMs = 5000;
        private const int RetryDelayMs = 5000;
        private const int HeartbeatMs = 20000;
        private const int SilenceMs = 50000;
        private const int PollMs = 250;
        private const int EventScenes = 4;

        private static readonly SceneInfo[] NoScenes = new SceneInfo[0];
        private static readonly Regex SceneUuidPattern = new Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\\z", RegexOptions.CultureInvariant);
        private static readonly RNGCryptoServiceProvider Rng = new RNGCryptoServiceProvider();

        private readonly int relayPort;
        private readonly object configureLock = new object();
        private readonly object sync = new object();
        private readonly Dictionary<string, SessionToken> tokens = new Dictionary<string, SessionToken>(StringComparer.Ordinal);
        private int generation;
        private bool disposed;
        private bool enabled;
        private ObsSettings settings = new ObsSettings();
        private string state = "disconnected";
        private string error = "";
        private bool vendorReady;
        private string obsName = "";
        private string mediaBindAddress = "";
        private int actualMediaPort;
        private bool identityConfirmed;
        private bool portManaged;
        private SceneInfo[] scenes = NoScenes;
        private TransportInfo currentTransport;
        private ControlSession session;
        private RelayServer relay;

        public Connection(int relayPort)
        {
            if (relayPort < 1 || relayPort > 65535) throw new ArgumentOutOfRangeException("relayPort");
            this.relayPort = relayPort;
        }

        // ---------------------------------------------------------------- oeffentliche API

        public bool Configured
        {
            get { lock (sync) { return IsConfiguredLocked(); } }
        }

        internal int Generation
        {
            get { return Thread.VolatileRead(ref generation); }
        }

        // Passwort wird nur im Speicher gehalten und nie zurueckgegeben. Ungueltige Eingaben aendern nichts am Bestand.
        public void Configure(string json, string password)
        {
            ObsSettings parsed = ParseSettings(json);
            if (password == null) password = "";
            if (password.Length > MaxPasswordLength) throw new ArgumentException(ErrSettings);
            lock (configureLock)
            {
                if (disposed) throw new ObjectDisposedException("Connection");
                StopAll();
                if (!parsed.Enabled)
                {
                    lock (sync) { settings = parsed; }
                    return;
                }
                RelayServer r = new RelayServer(this, relayPort);
                r.Start();
                ControlSession s;
                lock (sync)
                {
                    settings = parsed;
                    enabled = true;
                    state = "connecting";
                    error = "";
                    relay = r;
                    s = new ControlSession(generation, parsed, password);
                    session = s;
                }
                Thread t = new Thread(ControlMain, 512 * 1024);
                t.IsBackground = true;
                t.Name = "FreakShowObsControl";
                s.Thread = t;
                t.Start(s);
            }
        }

        public void Disconnect()
        {
            lock (configureLock)
            {
                StopAll();
            }
        }

        public void Dispose()
        {
            lock (configureLock)
            {
                if (disposed) return;
                StopAll();
                lock (sync) { disposed = true; }
            }
        }

        public string GetStatusJson()
        {
            Dictionary<string, object> d = new Dictionary<string, object>();
            RelayServer r;
            bool configured;
            bool vendor;
            string stateText;
            string errorText;
            ObsSettings cfg;
            lock (sync)
            {
                r = relay;
                configured = IsConfiguredLocked();
                vendor = vendorReady;
                stateText = state;
                errorText = error;
                cfg = settings;
                d["obsName"] = obsName;
                d["mediaBindAddress"] = mediaBindAddress;
                d["mediaPort"] = actualMediaPort > 0 ? actualMediaPort : cfg.MediaPort;
                d["identityConfirmed"] = identityConfirmed;
                d["portManaged"] = portManaged;
            }
            if (r != null && configured && !r.IsListening) r.Start();
            bool listening = r != null && r.IsListening;
            bool ready = configured && vendor && listening;
            if (configured && vendor && !listening) errorText = ErrRelay;
            d["configured"] = configured;
            d["state"] = stateText;
            d["ready"] = ready;
            d["error"] = errorText ?? "";
            d["errorCode"] = errorText == ErrAuth ? "authentication" : errorText == ErrUnreachable ? "network_error" : errorText == ErrPluginMissing ? "plugin_missing" : errorText == ErrPluginRefused ? "plugin_refused" : errorText == ErrRelay ? "relay" : errorText == ErrTimeout ? "timeout" : errorText == ErrProtocol ? "protocol_error" : "";
            d["host"] = cfg.Host;
            d["port"] = cfg.Enabled ? cfg.Port : 0;
            d["fps"] = cfg.Fps;
            d["quality"] = cfg.Quality;
            d["protocol"] = ready ? 2 : 0;
            d["config"] = cfg.ToPublic();
            return ToJson(d);
        }

        public string GetScenesJson()
        {
            bool configured;
            bool vendor;
            RelayServer r;
            SceneInfo[] list;
            lock (sync)
            {
                configured = IsConfiguredLocked();
                vendor = vendorReady;
                r = relay;
                list = scenes;
            }
            Dictionary<string, object> d = new Dictionary<string, object>();
            List<object> items = new List<object>();
            if (configured)
            {
                if (!vendor || r == null || !r.IsListening) throw new InvalidOperationException(ErrNotReady);
                for (int i = 0; i < list.Length; i++)
                {
                    Dictionary<string, object> item = new Dictionary<string, object>();
                    item["uuid"] = list[i].Uuid;
                    item["name"] = list[i].Name;
                    items.Add(item);
                }
            }
            d["scenes"] = items;
            d["protocol"] = 2;
            return ToJson(d);
        }

        // Ausnahmen: ArgumentException (Eingabe ungueltig), InvalidOperationException (nicht eingerichtet/nicht bereit),
        // KeyNotFoundException (Szene unbekannt). Meldungen enthalten nie Token oder Passwoerter.
        public string GetSessionJson(string scene, string origin, string remoteIp)
        {
            string uuid = NormalizeSceneUuid(scene);
            string host;
            string normalizedOrigin = NormalizeOrigin(origin, out host);
            string peer = NormalizePeer(remoteIp);
            if (uuid == null || normalizedOrigin == null || peer == null) throw new ArgumentException(ErrSessionInput);

            RelayServer r;
            int gen;
            lock (sync)
            {
                if (!IsConfiguredLocked()) throw new InvalidOperationException(ErrNotConfigured);
                if (!vendorReady || relay == null) throw new InvalidOperationException(ErrNotReady);
                if (FindSceneLocked(uuid) == null) throw new KeyNotFoundException(ErrSceneUnknown);
                r = relay;
                gen = generation;
            }
            if (!r.Start()) throw new InvalidOperationException(ErrRelay);

            string token = NewToken();
            lock (sync)
            {
                if (gen != generation || relay != r || !vendorReady) throw new InvalidOperationException(ErrNotReady);
                long now = Clock.Now;
                PruneTokensLocked(now);
                while (tokens.Count >= MaxTokens) RemoveOldestTokenLocked();
                tokens[token] = new SessionToken(uuid, normalizedOrigin, peer, gen, now + TokenLifetimeMs);
            }
            Dictionary<string, object> d = new Dictionary<string, object>();
            d["url"] = "http://" + host + ":" + relayPort.ToString(CultureInfo.InvariantCulture) + "/stream/" + uuid;
            d["token"] = token;
            d["expiresIn"] = TokenLifetimeMs / 1000;
            d["protocol"] = 2;
            return ToJson(d);
        }

        // ---------------------------------------------------------------- Relay-Anbindung (intern)

        // 0 = ok, 401 = Token/Origin/Peer/Szene/Generation passen nicht, 404 = Szene weg, 503 = nicht bereit.
        internal int ValidateStream(string token, string uuid, string origin, string peer, out TransportInfo transport)
        {
            transport = null;
            lock (sync)
            {
                SessionToken t;
                if (disposed || token == null || !tokens.TryGetValue(token, out t)) return 401;
                if (t.ExpiresAt <= Clock.Now)
                {
                    tokens.Remove(token);
                    return 401;
                }
                if (t.Generation != generation
                    || !String.Equals(t.Uuid, uuid, StringComparison.Ordinal)
                    || !String.Equals(t.Origin, origin, StringComparison.Ordinal)
                    || !String.Equals(t.Peer, peer, StringComparison.Ordinal)) return 401;
                if (!IsConfiguredLocked() || !vendorReady || currentTransport == null) return 503;
                if (FindSceneLocked(uuid) == null) return 404;
                transport = currentTransport;
                return 0;
            }
        }

        // Preflight: nur wenn fuer genau diese Szene/Origin/Peer ein unverbrauchtes Token ausgegeben wurde.
        internal bool HasIssued(string uuid, string origin, string peer)
        {
            lock (sync)
            {
                long now = Clock.Now;
                foreach (KeyValuePair<string, SessionToken> kv in tokens)
                {
                    SessionToken t = kv.Value;
                    if (t.ExpiresAt > now && t.Generation == generation
                        && String.Equals(t.Uuid, uuid, StringComparison.Ordinal)
                        && String.Equals(t.Origin, origin, StringComparison.Ordinal)
                        && String.Equals(t.Peer, peer, StringComparison.Ordinal)) return true;
                }
                return false;
            }
        }

        // ---------------------------------------------------------------- Zustand

        private bool IsConfiguredLocked()
        {
            return !disposed && enabled && settings.Host.Length > 0;
        }

        private SceneInfo FindSceneLocked(string uuid)
        {
            for (int i = 0; i < scenes.Length; i++)
                if (String.Equals(scenes[i].Uuid, uuid, StringComparison.Ordinal)) return scenes[i];
            return null;
        }

        private void PruneTokensLocked(long now)
        {
            List<string> expired = new List<string>();
            foreach (KeyValuePair<string, SessionToken> kv in tokens)
                if (kv.Value.ExpiresAt <= now) expired.Add(kv.Key);
            for (int i = 0; i < expired.Count; i++) tokens.Remove(expired[i]);
        }

        private void RemoveOldestTokenLocked()
        {
            string oldest = null;
            long min = Int64.MaxValue;
            foreach (KeyValuePair<string, SessionToken> kv in tokens)
            {
                if (kv.Value.ExpiresAt < min)
                {
                    min = kv.Value.ExpiresAt;
                    oldest = kv.Key;
                }
            }
            if (oldest == null) tokens.Clear();
            else tokens.Remove(oldest);
        }

        // Unter configureLock: erhoeht die Generation (widerruft Tokens/Viewer), beendet Control-Worker und Relay.
        private void StopAll()
        {
            ControlSession s;
            RelayServer r;
            lock (sync)
            {
                Interlocked.Increment(ref generation);
                s = session;
                r = relay;
                session = null;
                relay = null;
                enabled = false;
                state = "disconnected";
                error = "";
                vendorReady = false;
                currentTransport = null;
                scenes = NoScenes;
                ResetIdentityLocked();
                tokens.Clear();
                ObsSettings off = settings.Clone();
                off.Enabled = false;
                settings = off;
            }
            if (s != null) s.RequestStop();
            if (r != null) r.Shutdown();
            if (s != null)
            {
                Thread t = s.Thread;
                bool ended = true;
                if (t != null && t != Thread.CurrentThread && t.IsAlive)
                {
                    ended = t.Join(2500);
                    if (!ended)
                    {
                        s.Abort();
                        ended = t.Join(1000);
                    }
                }
                s.Release(ended);
            }
        }

        private void UpdateState(ControlSession s, string newState, string newError)
        {
            lock (sync)
            {
                if (s.Generation != generation) return;
                state = newState;
                if (newError != null) error = newError;
            }
        }

        internal bool IsCurrentTransport(TransportInfo transport)
        {
            lock (sync) { return !disposed && vendorReady && transport != null && currentTransport == transport; }
        }

        private void SetFailed(ControlSession s, string newState, string newError)
        {
            RelayServer r;
            lock (sync)
            {
                if (s.Generation != generation) return;
                state = newState;
                error = newError;
                vendorReady = false;
                currentTransport = null;
                scenes = NoScenes;
                ResetIdentityLocked();
                tokens.Clear();
                r = relay;
            }
            if (r != null) r.RetireUpstreamsExcept(null);
        }

        private void ResetIdentityLocked()
        {
            obsName = ""; mediaBindAddress = ""; actualMediaPort = 0;
            identityConfirmed = false; portManaged = false;
        }

        private void SetConnectionIdentity(Link l)
        {
            lock (sync)
            {
                if (l.S.Generation != generation) return;
                obsName = l.ObsName;
                mediaBindAddress = l.BindAddress;
                actualMediaPort = l.MediaPort;
                identityConfirmed = l.InfoConfirmed;
                portManaged = l.Managed;
            }
        }

        private void SetScenes(ControlSession s, SceneInfo[] list)
        {
            lock (sync)
            {
                if (s.Generation != generation) return;
                scenes = list;
            }
        }

        private void SetNotReady(ControlSession s, string message)
        {
            RelayServer r;
            lock (sync)
            {
                if (s.Generation != generation) return;
                vendorReady = false;
                currentTransport = null;
                error = message;
                tokens.Clear();
                r = relay;
            }
            if (r != null) r.RetireUpstreamsExcept(null);
        }

        private void SetReady(ControlSession s, TransportInfo transport)
        {
            RelayServer r;
            lock (sync)
            {
                if (s.Generation != generation) return;
                vendorReady = true;
                if (currentTransport != transport) tokens.Clear();
                currentTransport = transport;
                error = "";
                r = relay;
            }
            if (r != null) r.RetireUpstreamsExcept(transport);
        }

        // ---------------------------------------------------------------- Control-Worker

        private sealed class ObsFailure : Exception
        {
            public readonly bool IsAuth;

            public ObsFailure(string message, bool isAuth) : base(message)
            {
                IsAuth = isAuth;
            }
        }

        private sealed class StopSignal : Exception
        {
        }

        private sealed class ObsClosed : Exception
        {
            public readonly int Status;

            public ObsClosed(int status)
            {
                Status = status;
            }
        }

        private enum PendingKind
        {
            Info,
            Transport,
            Scenes,
            Heartbeat,
            Disable
        }

        private sealed class PendingRequest
        {
            public PendingKind Kind;
            public long Deadline;
        }

        private sealed class SessionToken
        {
            public readonly string Uuid;
            public readonly string Origin;
            public readonly string Peer;
            public readonly int Generation;
            public readonly long ExpiresAt;

            public SessionToken(string uuid, string origin, string peer, int generation, long expiresAt)
            {
                Uuid = uuid;
                Origin = origin;
                Peer = peer;
                Generation = generation;
                ExpiresAt = expiresAt;
            }
        }

        private sealed class ControlSession
        {
            public readonly int Generation;
            public readonly ObsSettings Settings;
            public string Password;
            public Thread Thread;
            public readonly CancellationTokenSource Cts = new CancellationTokenSource();
            public readonly ManualResetEvent Wake = new ManualResetEvent(false);
            private readonly object wsLock = new object();
            private ClientWebSocket ws;
            private volatile bool stopping;
            private volatile bool aborted;

            public ControlSession(int generation, ObsSettings settings, string password)
            {
                Generation = generation;
                Settings = settings;
                Password = password;
            }

            public bool Stopping
            {
                get { return stopping; }
            }

            public CancellationToken Token
            {
                get { return Cts.Token; }
            }

            // Weich: der Worker sendet noch das Abschalten des Medienservers und beendet sich dann selbst.
            public void RequestStop()
            {
                stopping = true;
                try { Wake.Set(); }
                catch (Exception) { }
            }

            public void Abort()
            {
                stopping = true;
                aborted = true;
                try { Cts.Cancel(); }
                catch (Exception) { }
                try { Wake.Set(); }
                catch (Exception) { }
                ClientWebSocket w;
                lock (wsLock) { w = ws; }
                if (w != null)
                {
                    try { w.Abort(); }
                    catch (Exception) { }
                }
            }

            public void SetSocket(ClientWebSocket w)
            {
                lock (wsLock) { ws = w; }
                if (aborted) throw new StopSignal();
            }

            public void ClearSocket()
            {
                lock (wsLock) { ws = null; }
            }

            public void Release(bool threadEnded)
            {
                Password = null;
                if (!threadEnded) return;
                try { Cts.Dispose(); }
                catch (Exception) { }
                try { Wake.Close(); }
                catch (Exception) { }
            }
        }

        // Empfaengt Frames einzeln (Poll mit Wartezeit), setzt Fragmente zusammen und begrenzt Nachrichten auf 1 MiB.
        private sealed class WsReceiver
        {
            private readonly ClientWebSocket ws;
            private readonly CancellationToken token;
            private readonly byte[] buffer = new byte[16384];
            private readonly MemoryStream acc = new MemoryStream();
            private Task<WebSocketReceiveResult> pending;
            public int CloseStatus;

            public WsReceiver(ClientWebSocket ws, CancellationToken token)
            {
                this.ws = ws;
                this.token = token;
            }

            // 0 = noch nichts, 1 = Nachricht, 2 = Gegenstelle hat geschlossen
            public int Poll(int waitMs, out string message)
            {
                message = null;
                long end = Clock.Now + waitMs;
                while (true)
                {
                    if (pending == null) pending = ws.ReceiveAsync(new ArraySegment<byte>(buffer), token);
                    long remaining = end - Clock.Now;
                    if (remaining < 0) remaining = 0;
                    if (!pending.Wait((int)remaining)) return 0;
                    WebSocketReceiveResult res = pending.Result;
                    pending = null;
                    if (res.MessageType == WebSocketMessageType.Close)
                    {
                        CloseStatus = res.CloseStatus.HasValue ? (int)res.CloseStatus.Value : 0;
                        return 2;
                    }
                    if (res.MessageType != WebSocketMessageType.Text) throw new ObsFailure(ErrProtocol, false);
                    if (acc.Length + res.Count > MaxMessageBytes) throw new ObsFailure(ErrProtocol, false);
                    acc.Write(buffer, 0, res.Count);
                    if (res.EndOfMessage)
                    {
                        message = Encoding.UTF8.GetString(acc.GetBuffer(), 0, (int)acc.Length);
                        acc.SetLength(0);
                        return 1;
                    }
                }
            }
        }

        private sealed class Link
        {
            public ControlSession S;
            public ClientWebSocket Ws;
            public WsReceiver Rx;
            public readonly Dictionary<string, PendingRequest> Pending = new Dictionary<string, PendingRequest>(StringComparer.Ordinal);
            public readonly object SendLock = new object();
            public int Counter;
            public bool SceneDirty;
            public bool TransportSent;
            public string ObsName = "";
            public string BindAddress = "";
            public int MediaPort;
            public bool InfoConfirmed;
            public bool Managed;
            public long LastSend;
            public long LastReceive;
            public TransportInfo Transport;
        }

        private void ControlMain(object arg)
        {
            ControlSession s = (ControlSession)arg;
            try
            {
                while (!s.Stopping)
                {
                    string failState = "retrying";
                    string failMessage = ErrClosed;
                    UpdateState(s, "connecting", null);
                    try
                    {
                        RunConnection(s);
                    }
                    catch (StopSignal)
                    {
                        break;
                    }
                    catch (ObsFailure ex)
                    {
                        failMessage = ex.Message;
                        if (ex.IsAuth) failState = "error";
                    }
                    catch (Exception)
                    {
                        failMessage = ErrUnreachable;
                    }
                    if (s.Stopping) break;
                    SetFailed(s, failState, failMessage);
                    try
                    {
                        if (s.Wake.WaitOne(RetryDelayMs)) break;
                    }
                    catch (Exception)
                    {
                        break;
                    }
                }
            }
            catch (Exception)
            {
            }
        }

        private void RunConnection(ControlSession s)
        {
            ObsSettings cfg = s.Settings;
            int stage = 0; // 0 verbindet, 1 verbunden (Handshake), 2 identifiziert
            using (ClientWebSocket ws = new ClientWebSocket())
            {
                ws.Options.AddSubProtocol("obswebsocket.json");
                ws.Options.KeepAliveInterval = TimeSpan.FromSeconds(20);
                ws.Options.Proxy = null;
                s.SetSocket(ws);
                try
                {
                    string hostPart = cfg.Host.IndexOf(':') >= 0 ? "[" + cfg.Host + "]" : cfg.Host;
                    Uri uri = new Uri((cfg.Secure ? "wss://" : "ws://") + hostPart + ":" + cfg.Port.ToString(CultureInfo.InvariantCulture) + "/");
                    Task connect = ws.ConnectAsync(uri, s.Token);
                    long connectEnd = Clock.Now + ConnectTimeoutMs;
                    while (!connect.Wait(100))
                    {
                        if (s.Stopping) throw new StopSignal();
                        if (Clock.Now >= connectEnd) throw new ObsFailure(ErrUnreachable, false);
                    }
                    stage = 1;
                    WsReceiver rx = new WsReceiver(ws, s.Token);
                    Handshake(s, ws, rx);
                    stage = 2;
                    UpdateState(s, "connected", "");
                    Link l = new Link();
                    l.S = s;
                    l.Ws = ws;
                    l.Rx = rx;
                    RunLink(l);
                }
                catch (StopSignal)
                {
                    throw;
                }
                catch (ObsFailure)
                {
                    throw;
                }
                catch (Exception)
                {
                    if (s.Stopping) throw new StopSignal();
                    throw new ObsFailure(stage == 0 ? ErrUnreachable : ErrClosed, false);
                }
                finally
                {
                    s.ClearSocket();
                    try { ws.Abort(); }
                    catch (Exception) { }
                }
            }
        }

        private static Dictionary<string, object> ParseMessage(string text)
        {
            Dictionary<string, object> m;
            try { m = FromJson(text) as Dictionary<string, object>; }
            catch (Exception) { m = null; }
            if (m == null) throw new ObsFailure(ErrProtocol, false);
            return m;
        }

        private static Dictionary<string, object> ReceiveOp(ControlSession s, WsReceiver rx, long deadline)
        {
            while (true)
            {
                if (s.Stopping) throw new StopSignal();
                if (Clock.Now >= deadline) throw new ObsFailure(ErrTimeout, false);
                string msg;
                int r = rx.Poll(PollMs, out msg);
                if (r == 2) throw new ObsClosed(rx.CloseStatus);
                if (r == 1) return ParseMessage(msg);
            }
        }

        private static int OpOf(Dictionary<string, object> m)
        {
            int op;
            return TryGetInt(m, "op", out op) ? op : -1;
        }

        private void Handshake(ControlSession s, ClientWebSocket ws, WsReceiver rx)
        {
            long deadline = Clock.Now + HandshakeTimeoutMs;
            Dictionary<string, object> hello = ReceiveOp(s, rx, deadline);
            Dictionary<string, object> d = AsDict(hello, "d");
            if (OpOf(hello) != 0 || d == null) throw new ObsFailure(ErrProtocol, false);

            Dictionary<string, object> identify = new Dictionary<string, object>();
            identify["rpcVersion"] = 1;
            identify["eventSubscriptions"] = EventScenes;
            bool sentAuth = false;
            Dictionary<string, object> auth = AsDict(d, "authentication");
            if (auth != null)
            {
                string challenge = AsString(auth, "challenge");
                string salt = AsString(auth, "salt");
                if (String.IsNullOrEmpty(challenge) || String.IsNullOrEmpty(salt)) throw new ObsFailure(ErrProtocol, false);
                if (String.IsNullOrEmpty(s.Password)) throw new ObsFailure(ErrAuth, true);
                identify["authentication"] = ComputeAuth(s.Password, salt, challenge);
                sentAuth = true;
            }
            Dictionary<string, object> frame = new Dictionary<string, object>();
            frame["op"] = 1;
            frame["d"] = identify;
            SendText(s, ws, ToJson(frame));

            Dictionary<string, object> reply;
            try
            {
                reply = ReceiveOp(s, rx, deadline);
            }
            catch (ObsClosed ex)
            {
                if (ex.Status == 4009) throw new ObsFailure(ErrAuth, true);
                throw new ObsFailure(ErrClosed, false);
            }
            catch (StopSignal)
            {
                throw;
            }
            catch (ObsFailure)
            {
                throw;
            }
            catch (Exception)
            {
                if (s.Stopping) throw new StopSignal();
                // Abruptes Ende direkt nach gesendeter Authentifizierung entspricht in der Praxis einem falschen Passwort.
                if (sentAuth) throw new ObsFailure(ErrAuth, true);
                throw new ObsFailure(ErrClosed, false);
            }
            if (OpOf(reply) != 2) throw new ObsFailure(ErrProtocol, false);
        }

        private void SendText(ControlSession s, ClientWebSocket ws, string json)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(json);
            if (bytes.Length > MaxMessageBytes) throw new ObsFailure(ErrProtocol, false);
            Task t = ws.SendAsync(new ArraySegment<byte>(bytes), WebSocketMessageType.Text, true, s.Token);
            if (!t.Wait(SendTimeoutMs)) throw new ObsFailure(ErrTimeout, false);
        }

        private void SendRequest(Link l, string type, Dictionary<string, object> data, PendingKind kind)
        {
            if (l.Pending.Count >= MaxPending) throw new ObsFailure(ErrProtocol, false);
            l.Counter++;
            string id = "fs" + l.Counter.ToString(CultureInfo.InvariantCulture);
            Dictionary<string, object> d = new Dictionary<string, object>();
            d["requestType"] = type;
            d["requestId"] = id;
            if (data != null) d["requestData"] = data;
            Dictionary<string, object> frame = new Dictionary<string, object>();
            frame["op"] = 6;
            frame["d"] = d;
            PendingRequest p = new PendingRequest();
            p.Kind = kind;
            p.Deadline = Clock.Now + RequestTimeoutMs;
            l.Pending[id] = p;
            lock (l.SendLock)
            {
                SendText(l.S, l.Ws, ToJson(frame));
            }
            l.LastSend = Clock.Now;
        }

        private void SendVendor(Link l, Dictionary<string, object> data, PendingKind kind, string requestType = "ConfigureTransport")
        {
            Dictionary<string, object> vendor = new Dictionary<string, object>();
            vendor["vendorName"] = "FreakShow";
            vendor["requestType"] = requestType;
            vendor["requestData"] = data;
            SendRequest(l, "CallVendorRequest", vendor, kind);
        }

        private void BeginTransport(Link l)
        {
            ObsSettings cfg = l.S.Settings;
            l.Transport = new TransportInfo(NewToken(), cfg.Host, l.MediaPort);
            Dictionary<string, object> transport = new Dictionary<string, object>();
            transport["enabled"] = true;
            transport["bindAddress"] = cfg.Lan ? "0.0.0.0" : "127.0.0.1";
            transport["port"] = l.MediaPort;
            transport["token"] = l.Transport.Token;
            transport["fps"] = cfg.Fps;
            transport["quality"] = cfg.Quality;
            transport["maxWidth"] = cfg.MaxWidth;
            transport["maxHeight"] = cfg.MaxHeight;
            l.TransportSent = true;
            SendVendor(l, transport, PendingKind.Transport);
        }

        private void RunLink(Link l)
        {
            ControlSession s = l.S;
            ObsSettings cfg = s.Settings;
            l.MediaPort = cfg.MediaPort;
            l.BindAddress = cfg.Lan ? "0.0.0.0" : "127.0.0.1";
            l.LastSend = Clock.Now;
            l.LastReceive = Clock.Now;
            SendVendor(l, new Dictionary<string, object>(), PendingKind.Info, "GetConnectionInfo");
            SendRequest(l, "GetSceneList", null, PendingKind.Scenes);

            while (true)
            {
                if (s.Stopping)
                {
                    SendDisable(l);
                    return;
                }
                string msg;
                int r = l.Rx.Poll(PollMs, out msg);
                if (r == 2) throw new ObsFailure(ErrClosed, false);
                long now = Clock.Now;
                if (r == 1)
                {
                    l.LastReceive = now;
                    HandleMessage(l, msg);
                }
                foreach (PendingRequest p in l.Pending.Values)
                    if (now > p.Deadline) throw new ObsFailure(ErrTimeout, false);
                if (now - l.LastReceive > SilenceMs) throw new ObsFailure(ErrTimeout, false);
                if (s.Stopping) continue;

                if (l.SceneDirty && !HasPending(l, PendingKind.Scenes))
                {
                    l.SceneDirty = false;
                    SendRequest(l, "GetSceneList", null, PendingKind.Scenes);
                }
                else if (now - l.LastSend > HeartbeatMs && !HasPending(l, PendingKind.Heartbeat))
                {
                    SendRequest(l, "GetVersion", null, PendingKind.Heartbeat);
                }
            }
        }

        private static bool HasPending(Link l, PendingKind kind)
        {
            foreach (PendingRequest p in l.Pending.Values)
                if (p.Kind == kind) return true;
            return false;
        }

        // Best effort beim Beenden: Medienserver in OBS abschalten und kurz auf die Antwort warten.
        private void SendDisable(Link l)
        {
            if (!l.TransportSent) return;
            try
            {
                Dictionary<string, object> off = new Dictionary<string, object>();
                off["enabled"] = false;
                l.Pending.Clear();
                SendVendor(l, off, PendingKind.Disable);
                long end = Clock.Now + 700;
                while (Clock.Now < end && l.Pending.Count > 0)
                {
                    string msg;
                    int r = l.Rx.Poll(100, out msg);
                    if (r == 2) break;
                    if (r == 1)
                    {
                        Dictionary<string, object> m = ParseMessage(msg);
                        Dictionary<string, object> d = AsDict(m, "d");
                        string id = d == null ? null : AsString(d, "requestId");
                        if (OpOf(m) == 7 && id != null) l.Pending.Remove(id);
                    }
                }
            }
            catch (Exception)
            {
            }
        }

        private void HandleMessage(Link l, string text)
        {
            Dictionary<string, object> m = ParseMessage(text);
            int op = OpOf(m);
            Dictionary<string, object> d = AsDict(m, "d");
            if (d == null) return;
            if (op == 5)
            {
                string type = AsString(d, "eventType");
                if (type == "SceneListChanged" || type == "SceneNameChanged" || type == "SceneCreated" || type == "SceneRemoved")
                    l.SceneDirty = true;
            }
            else if (op == 7)
            {
                HandleResponse(l, d);
            }
        }

        private void HandleResponse(Link l, Dictionary<string, object> d)
        {
            string id = AsString(d, "requestId");
            PendingRequest p;
            if (id == null || !l.Pending.TryGetValue(id, out p)) return;
            l.Pending.Remove(id);
            Dictionary<string, object> status = AsDict(d, "requestStatus");
            bool result = false;
            object flag;
            if (status != null && status.TryGetValue("result", out flag) && flag is bool) result = (bool)flag;
            Dictionary<string, object> data = AsDict(d, "responseData");

            if (p.Kind == PendingKind.Scenes)
            {
                if (!result) throw new ObsFailure(ErrScenes, false);
                SetScenes(l.S, ParseScenes(data));
            }
            else if (p.Kind == PendingKind.Info)
            {
                ApplyConnectionInfo(l, result, data, status);
            }
            else if (p.Kind == PendingKind.Transport)
            {
                ApplyTransportResponse(l, result, data);
            }
        }

        private void ApplyConnectionInfo(Link l, bool result, Dictionary<string, object> data, Dictionary<string, object> status)
        {
            int code;
            if (!result)
            {
                if (status != null && TryGetInt(status, "code", out code) && code == 600)
                {
                    // Plugin 2.0 has no identity request. Keep the explicit host/port and mark the name unconfirmed.
                    SetConnectionIdentity(l);
                    BeginTransport(l);
                    return;
                }
                SetNotReady(l.S, ErrProtocol);
                return;
            }
            Dictionary<string, object> inner = AsDict(data, "responseData");
            int protocol, port;
            object ok, managed;
            string name = inner == null ? null : AsString(inner, "name");
            string bind = inner == null ? null : AsString(inner, "bindAddress");
            IPAddress address;
            if (inner == null || !inner.TryGetValue("ok", out ok) || !(ok is bool) || !(bool)ok ||
                !TryGetInt(inner, "protocol", out protocol) || protocol != 2 ||
                !TryGetInt(inner, "port", out port) || port < 1024 || port > 65535 ||
                !inner.TryGetValue("managed", out managed) || !(managed is bool) ||
                String.IsNullOrWhiteSpace(name) || Encoding.UTF8.GetByteCount(name) > 128 ||
                String.IsNullOrEmpty(bind) || !IPAddress.TryParse(bind, out address) || address.AddressFamily != AddressFamily.InterNetwork)
            { SetNotReady(l.S, ErrProtocol); return; }
            foreach (char c in name) if (Char.IsControl(c)) { SetNotReady(l.S, ErrProtocol); return; }
            l.ObsName = name.Trim();
            l.InfoConfirmed = true;
            l.Managed = (bool)managed;
            if (l.Managed) { l.MediaPort = port; l.BindAddress = address.ToString(); }
            SetConnectionIdentity(l);
            BeginTransport(l);
        }

        private void ApplyTransportResponse(Link l, bool result, Dictionary<string, object> data)
        {
            Dictionary<string, object> inner = result ? AsDict(data, "responseData") : null;
            if (inner == null)
            {
                SetNotReady(l.S, ErrPluginMissing);
                return;
            }
            object okValue;
            bool ok = inner.TryGetValue("ok", out okValue) && okValue is bool && (bool)okValue;
            int protocol;
            if (!TryGetInt(inner, "protocol", out protocol)) protocol = 0;
            if (!ok)
            {
                SetNotReady(l.S, ErrPluginRefused);
                return;
            }
            if (protocol != 2)
            {
                SetNotReady(l.S, ErrPluginMissing);
                return;
            }
            int port;
            if (!TryGetInt(inner, "port", out port) || port < 1024 || port > 65535)
            {
                SetNotReady(l.S, ErrPluginRefused);
                return;
            }
            if (port != l.Transport.Port)
            {
                l.Transport = new TransportInfo(l.Transport.Token, l.Transport.Host, port);
                l.MediaPort = port;
                SetConnectionIdentity(l);
            }
            SetReady(l.S, l.Transport);
        }

        private static SceneInfo[] ParseScenes(Dictionary<string, object> data)
        {
            IEnumerable items = AsList(data, "scenes");
            if (items == null) throw new ObsFailure(ErrScenes, false);
            List<SceneInfo> list = new List<SceneInfo>();
            HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);
            foreach (object item in items)
            {
                Dictionary<string, object> sc = item as Dictionary<string, object>;
                if (sc == null) continue;
                string uuid = NormalizeSceneUuid(AsString(sc, "sceneUuid"));
                string name = AsString(sc, "sceneName");
                if (uuid == null || name == null || !seen.Add(uuid)) continue;
                if (name.Length > 256) name = name.Substring(0, 256);
                list.Add(new SceneInfo(uuid, name));
                if (list.Count >= MaxScenes) break;
            }
            return list.ToArray();
        }

        // ---------------------------------------------------------------- Hilfsfunktionen (intern, fuer Tests)

        internal static string ComputeAuth(string password, string salt, string challenge)
        {
            using (SHA256 sha = SHA256.Create())
            {
                byte[] secret = sha.ComputeHash(Encoding.UTF8.GetBytes((password ?? "") + salt));
                string secretText = Convert.ToBase64String(secret);
                return Convert.ToBase64String(sha.ComputeHash(Encoding.UTF8.GetBytes(secretText + challenge)));
            }
        }

        internal static string NewToken()
        {
            byte[] b = new byte[32];
            lock (Rng) { Rng.GetBytes(b); }
            StringBuilder sb = new StringBuilder(64);
            for (int i = 0; i < b.Length; i++) sb.Append(b[i].ToString("x2", CultureInfo.InvariantCulture));
            return sb.ToString();
        }

        internal static string NormalizeSceneUuid(string value)
        {
            if (value == null || !SceneUuidPattern.IsMatch(value)) return null;
            return value.ToLowerInvariant();
        }

        internal static string NormalizeOrigin(string origin)
        {
            string host;
            return NormalizeOrigin(origin, out host);
        }

        // Liefert "schema://host[:port]" in Kleinschreibung; host enthaelt bei IPv6 die eckigen Klammern.
        internal static string NormalizeOrigin(string origin, out string host)
        {
            host = null;
            if (String.IsNullOrEmpty(origin) || origin.Length > 300) return null;
            Uri u;
            if (!Uri.TryCreate(origin, UriKind.Absolute, out u)) return null;
            if (u.Scheme != Uri.UriSchemeHttp && u.Scheme != Uri.UriSchemeHttps) return null;
            if (u.UserInfo.Length > 0 || u.Query.Length > 0 || u.Fragment.Length > 0 || u.PathAndQuery != "/") return null;
            if (u.Host.Length == 0) return null;
            host = u.Host.ToLowerInvariant();
            IPAddress address;
            if (IPAddress.TryParse(host.Trim('[', ']'), out address) && address.AddressFamily == AddressFamily.InterNetworkV6)
                host = "[" + address.ToString().ToLowerInvariant() + "]";
            string authority = host + (u.IsDefaultPort ? "" : ":" + u.Port.ToString(CultureInfo.InvariantCulture));
            for (int i = 0; i < authority.Length; i++)
                if (authority[i] < 0x21 || authority[i] > 0x7e) return null;
            return u.Scheme + "://" + authority;
        }

        internal static string NormalizePeer(string ip)
        {
            IPAddress a;
            if (String.IsNullOrEmpty(ip) || !IPAddress.TryParse(ip.Trim(), out a)) return null;
            return NormalizePeer(a);
        }

        // IPv4-gemappte IPv6-Adressen werden zu IPv4, jede Loopback-Adresse zu 127.0.0.1, Scope-IDs entfallen.
        internal static string NormalizePeer(IPAddress a)
        {
            if (a.AddressFamily == AddressFamily.InterNetworkV6 && a.IsIPv4MappedToIPv6) a = a.MapToIPv4();
            if (IPAddress.IsLoopback(a)) return "127.0.0.1";
            if (a.AddressFamily == AddressFamily.InterNetworkV6) a = new IPAddress(a.GetAddressBytes());
            return a.ToString();
        }

        internal static string NormalizeHost(string host)
        {
            if (host == null) return null;
            host = host.Trim();
            if (host.Length >= 2 && host[0] == '[' && host[host.Length - 1] == ']') host = host.Substring(1, host.Length - 2);
            if (host.Length == 0 || host.Length > 253) return null;
            if (host.IndexOf(':') >= 0)
            {
                IPAddress ip;
                if (!IPAddress.TryParse(host, out ip) || ip.AddressFamily != AddressFamily.InterNetworkV6) return null;
                string text = ip.ToString();
                return text.IndexOf('%') >= 0 ? null : text;
            }
            UriHostNameType type = Uri.CheckHostName(host);
            if (type != UriHostNameType.Dns && type != UriHostNameType.IPv4) return null;
            return host.ToLowerInvariant();
        }

        internal static ObsSettings ParseSettings(string json)
        {
            Dictionary<string, object> d = null;
            if (!String.IsNullOrWhiteSpace(json) && json.Length <= 65536)
            {
                try { d = FromJson(json) as Dictionary<string, object>; }
                catch (Exception) { d = null; }
            }
            if (d == null) throw new ArgumentException(ErrSettings);
            ObsSettings s = new ObsSettings();
            s.Enabled = ReadBool(d, "enabled", false);
            s.Secure = ReadBool(d, "secure", false);
            s.Lan = ReadBool(d, "lan", false);
            int port = ReadInt(d, "port", 4455);
            int mediaPort = ReadInt(d, "mediaPort", 18084);
            s.Fps = Clamp(ReadInt(d, "fps", 60), 30, 144);
            s.Quality = Clamp(ReadInt(d, "quality", 95), 90, 100);
            s.MaxWidth = Clamp(ReadInt(d, "maxWidth", 3840), 16, 3840);
            s.MaxHeight = Clamp(ReadInt(d, "maxHeight", 2160), 16, 2160);
            string host = NormalizeHost(ReadString(d, "host"));
            bool portsOk = port >= 1 && port <= 65535 && mediaPort >= 1 && mediaPort <= 65535;
            if (s.Enabled && (host == null || !portsOk)) throw new ArgumentException(ErrSettings);
            s.Host = host ?? "";
            s.Port = (port >= 1 && port <= 65535) ? port : 4455;
            s.MediaPort = (mediaPort >= 1 && mediaPort <= 65535) ? mediaPort : 18084;
            return s;
        }

        private static int Clamp(int value, int min, int max)
        {
            return value < min ? min : (value > max ? max : value);
        }

        // ---------------------------------------------------------------- JSON

        internal static string ToJson(object value)
        {
            return new JavaScriptSerializer().Serialize(value);
        }

        internal static object FromJson(string text)
        {
            JavaScriptSerializer serializer = new JavaScriptSerializer();
            serializer.MaxJsonLength = MaxMessageBytes + 1024;
            return serializer.DeserializeObject(text);
        }

        private static bool ReadBool(Dictionary<string, object> d, string key, bool fallback)
        {
            object o;
            if (!d.TryGetValue(key, out o) || o == null) return fallback;
            if (!(o is bool)) throw new ArgumentException(ErrSettings);
            return (bool)o;
        }

        private static int ReadInt(Dictionary<string, object> d, string key, int fallback)
        {
            object o;
            if (!d.TryGetValue(key, out o) || o == null) return fallback;
            int value;
            if (!TryGetInt(d, key, out value)) throw new ArgumentException(ErrSettings);
            return value;
        }

        private static string ReadString(Dictionary<string, object> d, string key)
        {
            object o;
            if (!d.TryGetValue(key, out o) || o == null) return null;
            string s = o as string;
            if (s == null) throw new ArgumentException(ErrSettings);
            return s;
        }

        internal static bool TryGetInt(Dictionary<string, object> d, string key, out int value)
        {
            value = 0;
            object o;
            if (d == null || !d.TryGetValue(key, out o) || o == null) return false;
            try
            {
                if (o is int)
                {
                    value = (int)o;
                    return true;
                }
                if (o is long)
                {
                    long l = (long)o;
                    if (l < Int32.MinValue || l > Int32.MaxValue) return false;
                    value = (int)l;
                    return true;
                }
                if (o is decimal || o is double)
                {
                    double v = Convert.ToDouble(o, CultureInfo.InvariantCulture);
                    if (v != Math.Floor(v) || v < Int32.MinValue || v > Int32.MaxValue) return false;
                    value = (int)v;
                    return true;
                }
            }
            catch (Exception)
            {
            }
            return false;
        }

        private static string AsString(Dictionary<string, object> d, string key)
        {
            object o;
            if (d == null || !d.TryGetValue(key, out o)) return null;
            return o as string;
        }

        private static Dictionary<string, object> AsDict(Dictionary<string, object> d, string key)
        {
            object o;
            if (d == null || !d.TryGetValue(key, out o)) return null;
            return o as Dictionary<string, object>;
        }

        private static IEnumerable AsList(Dictionary<string, object> d, string key)
        {
            object o;
            if (d == null || !d.TryGetValue(key, out o)) return null;
            if (o is string || o is IDictionary) return null;
            return o as IEnumerable;
        }
    }
}
