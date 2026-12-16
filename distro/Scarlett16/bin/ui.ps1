# Scarlett16 terminal UI: a full-window canvas (truecolor, deep violet fading into scarlet), the shadowed
# block logo with a moving gradient and a shine, glass cards with flowing borders, an arrow-key menu with a
# description card, a text field with a blinking caret, pills, meters and the running-game pulse.
# Drawing is done by a small C# canvas (compiled once into cache\); only the rows that move are re-sent.
# Dot-sourced by scarlett16.ps1, which defines T (English / Polish text).

$script:UiSource = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Runtime.InteropServices;

namespace ScarlettUi {
    // The new lines of a log the game is still writing, read from where the last read stopped, into a
    // list shared by several logs (the oldest dropped past Max).
    public class Tail {
        readonly string path; long pos; readonly StringBuilder part = new StringBuilder();
        readonly List<string> into; public int Max = 400;
        static readonly Regex Ansi = new Regex(@"\x1b\[[0-9;?]*[A-Za-z]");
        public Tail(string path, List<string> into) { this.path = path; this.into = into; }
        public bool Poll() {
            try {
                if (!File.Exists(path)) return false;
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
                    if (fs.Length < pos) pos = 0;
                    if (fs.Length == pos) return false;
                    fs.Seek(pos, SeekOrigin.Begin);
                    var buf = new byte[(int)Math.Min(fs.Length - pos, 1 << 20)];
                    int n = fs.Read(buf, 0, buf.Length); pos += n;
                    part.Append(Encoding.UTF8.GetString(buf, 0, n));
                }
            } catch { return false; }
            string s = part.ToString(); int last = s.LastIndexOf('\n');
            if (last < 0) return false;
            foreach (var line in s.Substring(0, last).Split('\n')) {
                var l = Ansi.Replace(line.TrimEnd('\r'), "");
                if (l.Trim().Length > 0) into.Add(l);
            }
            part.Clear(); part.Append(s.Substring(last + 1));
            if (into.Count > Max) into.RemoveRange(0, into.Count - Max);
            return true;
        }
    }

    // nvidia-smi in its own loop (one line a second), read on a thread; Last is its latest line.
    public class Smi {
        Process p; public volatile string Last;
        public bool Start(string exe) {
            try {
                var si = new ProcessStartInfo(exe, "--query-gpu=utilization.gpu,temperature.gpu,power.draw,clocks.gr,memory.used,memory.total,fan.speed --format=csv,noheader,nounits -lms 1000");
                si.UseShellExecute = false; si.RedirectStandardOutput = true; si.CreateNoWindow = true;
                p = Process.Start(si);
                var t = new Thread(() => { try { string l; while ((l = p.StandardOutput.ReadLine()) != null) Last = l; } catch { } });
                t.IsBackground = true; t.Start();
                return true;
            } catch { return false; }
        }
        public void Stop() { try { if (p != null && !p.HasExited) p.Kill(); } catch { } }
    }

    public static class Sys {
        [StructLayout(LayoutKind.Sequential)]
        struct MemStatus { public uint Length, Load; public ulong TotalPhys, AvailPhys, TotalPage, AvailPage, TotalVirtual, AvailVirtual, AvailExtended; }
        [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref MemStatus m);
        // The PC's memory in GB: { total, in use }; null when it cannot be read.
        public static double[] Memory() {
            var m = new MemStatus(); m.Length = (uint)Marshal.SizeOf(typeof(MemStatus));
            if (!GlobalMemoryStatusEx(ref m)) return null;
            return new double[] { m.TotalPhys / 1073741824.0, (m.TotalPhys - m.AvailPhys) / 1073741824.0 };
        }
    }

    public static class Con {
        [DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int h);
        [DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m);
        [DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr h, uint m);
    }

    public class Canvas {
        public int W, H;
        public char[] Ch; public int[] Fg; public int[] Bg; public bool[] Bold;

        public Canvas(int w, int h) {
            W = Math.Max(20, w); H = Math.Max(10, h);
            int n = W * H;
            Ch = new char[n]; Fg = new int[n]; Bg = new int[n]; Bold = new bool[n];
        }

        static int R(int c) { return (c >> 16) & 255; }
        static int G(int c) { return (c >> 8) & 255; }
        static int B(int c) { return c & 255; }
        static int Cl(double v) { return v < 0 ? 0 : (v > 255 ? 255 : (int)v); }
        public static int Rgb(double r, double g, double b) { return (Cl(r) << 16) | (Cl(g) << 8) | Cl(b); }
        public static int Blend(int a, int b, double f) {
            if (f <= 0) return a; if (f >= 1) return b;
            return Rgb(R(a) + (R(b) - R(a)) * f, G(a) + (G(b) - G(a)) * f, B(a) + (B(b) - B(a)) * f);
        }
        public static int Mix(int[] s, double t) {
            if (s.Length == 1 || t <= 0) return s[0];
            if (t >= 1) return s[s.Length - 1];
            double p = t * (s.Length - 1); int i = (int)Math.Floor(p);
            return Blend(s[i], s[i + 1], p - i);
        }
        public static int Cyc(int[] s, double t) { return Mix(s, t - Math.Floor(t)); }

        public bool In(int x, int y) { return x >= 0 && y >= 0 && x < W && y < H; }

        public void Clear(int top, int bottom, int fg) {
            for (int y = 0; y < H; y++) {
                double t = H > 1 ? (double)y / (H - 1) : 0;
                int bg = Blend(top, bottom, t * t * 0.6 + t * 0.4);
                for (int x = 0; x < W; x++) { int i = y * W + x; Ch[i] = ' '; Fg[i] = fg; Bg[i] = bg; Bold[i] = false; }
            }
        }

        // A low sun: a warm glow from below the bottom edge, fading upwards and to the sides.
        public void Glow(int color, double radius, double strength) {
            double cx = W / 2.0, cy = H + 3;
            for (int y = 0; y < H; y++)
                for (int x = 0; x < W; x++) {
                    double dx = (x - cx) / 2.2, dy = y - cy;
                    double d = Math.Sqrt(dx * dx + dy * dy) / radius;
                    if (d >= 1) continue;
                    int i = y * W + x;
                    Bg[i] = Blend(Bg[i], color, (1 - d) * (1 - d) * strength);
                }
        }
        // Faint stars on the empty background; each one breathes on its own clock.
        public void Stars(int seed, int count, double t, int color) {
            var rnd = new Random(seed);
            for (int n = 0; n < count; n++) {
                int x = rnd.Next(W), y = 1 + rnd.Next(Math.Max(1, H - 3));
                double ph = rnd.NextDouble() * 6.283, sp = 0.6 + rnd.NextDouble() * 1.4;
                double a = 0.25 + 0.75 * (0.5 + 0.5 * Math.Sin(t * sp + ph));
                int i = y * W + x;
                if (Ch[i] != ' ') continue;
                Ch[i] = rnd.NextDouble() < 0.2 ? '\u2022' : '\u00B7';
                Fg[i] = Blend(Bg[i], color, a * 0.8);
            }
        }

        // fg or bg below 0 keeps what is there.
        public void Put(int x, int y, char c, int fg, int bg, bool bold) {
            if (!In(x, y)) return;
            int i = y * W + x; Ch[i] = c;
            if (fg >= 0) Fg[i] = fg;
            if (bg >= 0) Bg[i] = bg;
            Bold[i] = bold;
        }
        public int Text(int x, int y, string s, int fg, int bg, bool bold) {
            for (int i = 0; i < s.Length; i++) Put(x + i, y, s[i], fg, bg, bold);
            return x + s.Length;
        }
        public int Grad(int x, int y, string s, int[] stops, double t0, double t1, int bg, bool bold) {
            int n = Math.Max(1, s.Length - 1);
            for (int i = 0; i < s.Length; i++) Put(x + i, y, s[i], Cyc(stops, t0 + (t1 - t0) * i / n), bg, bold);
            return x + s.Length;
        }
        // Background across a run of cells, from the stops (phase moves it), blended over what is there.
        public void BgGrad(int x, int y, int w, int[] stops, double phase, double span, double alpha) {
            for (int i = 0; i < w; i++) {
                if (!In(x + i, y)) continue;
                int k = y * W + x + i;
                Bg[k] = Blend(Bg[k], Cyc(stops, phase + span * i / Math.Max(1, w - 1)), alpha);
            }
        }
        // A see-through panel: the background underneath, tinted; characters cleared.
        public void Glass(int x, int y, int w, int h, int tint, double alpha) {
            for (int yy = y; yy < y + h; yy++)
                for (int xx = x; xx < x + w; xx++) {
                    if (!In(xx, yy)) continue;
                    int k = yy * W + xx; Ch[k] = ' '; Bold[k] = false; Bg[k] = Blend(Bg[k], tint, alpha);
                }
        }
        // A rounded card with a border whose gradient runs around it (phase moves it).
        public void Card(int x, int y, int w, int h, int[] stops, double phase, int tint, double alpha) {
            Glass(x, y, w, h, tint, alpha);
            int per = 2 * (w + h); int p = 0;
            for (int i = 0; i < w; i++, p++) Put(x + i, y, i == 0 ? '┌' : (i == w - 1 ? '┐' : '─'), Cyc(stops, phase + (double)p / per), -1, false);
            for (int j = 1; j < h - 1; j++, p++) Put(x + w - 1, y + j, '│', Cyc(stops, phase + (double)p / per), -1, false);
            for (int i = w - 1; i >= 0; i--, p++) Put(x + i, y + h - 1, i == 0 ? '└' : (i == w - 1 ? '┘' : '─'), Cyc(stops, phase + (double)p / per), -1, false);
            for (int j = h - 2; j >= 1; j--, p++) Put(x, y + j, '│', Cyc(stops, phase + (double)p / per), -1, false);
            // Corner brackets: heavy and bright, three cells along each edge.
            int lit = 0xFFFFFF;
            for (int c = 0; c < 4; c++) {
                int cx = (c & 1) == 0 ? x : x + w - 1, cy = (c & 2) == 0 ? y : y + h - 1;
                int dx = (c & 1) == 0 ? 1 : -1, dy = (c & 2) == 0 ? 1 : -1;
                int k = cy * W + cx; if (!In(cx, cy)) continue;
                char corner = c == 0 ? '┏' : (c == 1 ? '┓' : (c == 2 ? '┗' : '┛'));
                int col = Blend(Fg[k], lit, 0.55);
                Put(cx, cy, corner, col, -1, true);
                for (int q = 1; q <= 2; q++) { Put(cx + dx * q, cy, '━', Blend(col, Fg[k], q * 0.2), -1, true); }
                if (h > 4) Put(cx, cy + dy, '┃', col, -1, true);
            }
        }
        // The shadowed block logo: blocks take the moving gradient and a passing shine; shadow lines are dimmer.
        public void Logo(int x, int y, string[] rows, int[] stops, double phase, double shine) {
            int w = rows[0].Length;
            for (int r = 0; r < rows.Length; r++)
                for (int c = 0; c < rows[r].Length; c++) {
                    char ch = rows[r][c];
                    if (ch == ' ' || !In(x + c, y + r)) continue;
                    double t = (c + r * 2.5) / (w + 15.0) * 0.85 - phase;
                    int col = Cyc(stops, t);
                    int k = (y + r) * W + x + c;
                    if (ch == '█') {
                        double d = Math.Abs(c + r * 1.5 - shine);
                        if (d < 5) col = Blend(col, 0xFFFFFF, (1 - d / 5) * 0.6);
                        Put(x + c, y + r, ch, col, -1, false);
                    } else {
                        Put(x + c, y + r, ch, Blend(col, Bg[k], 0.55), -1, false);
                    }
                }
        }

        // Digits three rows high, each three columns and a gap; other characters a narrow gap.
        static readonly string[] BigRows = {
            "█▀█ ▀█  ▀▀█ ▀▀█ █ █ █▀▀ █▀▀ ▀▀█ █▀█ █▀█",
            "█ █  █  █▀▀  ▀█ ▀▀█ ▀▀█ █▀█   █ █▀█ ▀▀█",
            "▀▀▀ ▀▀▀ ▀▀▀ ▀▀▀   ▀ ▀▀▀ ▀▀▀   ▀ ▀▀▀ ▀▀▀" };
        public int Big(int x, int y, string s, int[] stops, double phase) {
            int x0 = x;
            foreach (char ch in s) {
                if (ch < '0' || ch > '9') { x += 2; continue; }
                int d = ch - '0';
                for (int r = 0; r < 3; r++)
                    for (int c = 0; c < 3; c++) {
                        char g = BigRows[r][d * 4 + c];
                        if (g != ' ') Put(x + c, y + r, g, Cyc(stops, (x + c - x0) / 28.0 - phase), -1, true);
                    }
                x += 4;
            }
            return x;
        }
        // A graph of values (oldest first, the newest at the right) h rows high, eight steps a row,
        // each column coloured by its height; an empty column is a faint baseline.
        public void Spark(int x, int y, int w, int h, double[] values, double top, int[] stops, int faint) {
            const string steps = " ▁▂▃▄▅▆▇█";
            int n = values.Length, start = Math.Max(0, n - w);
            for (int c = 0; c < w; c++) Put(x + c, y + h - 1, '▁', faint, -1, false);
            for (int i = start; i < n; i++) {
                int cx = x + w - (n - i);
                double v = top > 0 ? Math.Max(0, Math.Min(1, values[i] / top)) : 0;
                int units = (int)Math.Round(v * h * 8);
                int col = Mix(stops, v);
                for (int r = 0; r < h; r++) {
                    int u = Math.Max(0, Math.Min(8, units - r * 8));
                    if (u > 0) Put(cx, y + h - 1 - r, steps[u], col, -1, false);
                }
            }
        }
        // A thin bar of w cells (a heavy line on a light track), filled to ratio in halves of a cell,
        // in the gradient or in one colour when solid >= 0. Thin, so bars on rows one under another
        // stay apart.
        public void Bar(int x, int y, int w, double ratio, int[] stops, int solid, int faint) {
            double f = Math.Max(0, Math.Min(1, ratio)) * w;
            for (int i = 0; i < w; i++) {
                int col = solid >= 0 ? solid : Mix(stops, w > 1 ? (double)i / (w - 1) : 0);
                if (f >= i + 1) Put(x + i, y, '━', col, -1, true);
                else if (f >= i + 0.5) Put(x + i, y, '╸', col, -1, true);
                else Put(x + i, y, '─', faint, -1, false);
            }
        }

        public string Rows(int y0, int y1) {
            var sb = new StringBuilder();
            for (int y = Math.Max(0, y0); y <= Math.Min(H - 1, y1); y++) {
                sb.Append("\u001b[").Append(y + 1).Append(";1H");
                int lf = -1, lb = -1; int bold = -1;
                // Never the bottom-right cell: writing it can scroll some consoles.
                int end = y == H - 1 ? W - 1 : W;
                for (int x = 0; x < end; x++) {
                    int i = y * W + x;
                    int bd = Bold[i] ? 1 : 0;
                    if (bd != bold) { sb.Append(bd == 1 ? "\u001b[1m" : "\u001b[22m"); bold = bd; }
                    if (Fg[i] != lf) { sb.Append("\u001b[38;2;").Append(R(Fg[i])).Append(';').Append(G(Fg[i])).Append(';').Append(B(Fg[i])).Append('m'); lf = Fg[i]; }
                    if (Bg[i] != lb) { sb.Append("\u001b[48;2;").Append(R(Bg[i])).Append(';').Append(G(Bg[i])).Append(';').Append(B(Bg[i])).Append('m'); lb = Bg[i]; }
                    sb.Append(Ch[i]);
                }
                sb.Append("\u001b[0m");
            }
            return sb.ToString();
        }
        public string Frame() { return Rows(0, H - 1); }
        public string Plain() {
            var sb = new StringBuilder();
            for (int y = 0; y < H; y++) { sb.Append(new string(Ch, y * W, W).TrimEnd()).Append('\n'); }
            return sb.ToString();
        }
    }
}
'@

# --- palette ----------------------------------------------------------------------------------
$script:P = @{
    Text = 0xF6E8F0; Dim = 0xB08AA8; Faint = 0x5A3456; White = 0xFFFFFF; Ink = 0x12040C
    Violet = 0x7A2CF5; Orchid = 0xC070FF; Purple = 0xB01FC4; Crimson = 0xF01F5A; Coral = 0xFF6870; Scarlet = 0xFF3B2F; Gold = 0xFFCE60
    Ok = 0x40E0A0; Warn = 0xFFC44D; Err = 0xFF4E70
    BgTop = 0x0B0310; BgBottom = 0x2A0618; Sun = 0x6A0A22; Bar = 0x060109; Glass = 0x3A0F3E; Key = 0x4A1446; Field = 0x060109
}
# Violet through purple and crimson into scarlet: meters, bars and graphs; Cycle runs there and back (logo, borders).
[int[]]$script:Ramp = @($P.Violet, $P.Purple, $P.Crimson, $P.Scarlet)
[int[]]$script:Cycle = @($P.Violet, $P.Orchid, $P.Violet, $P.Purple, $P.Crimson, $P.Scarlet, $P.Crimson, $P.Purple, $P.Violet)
[int[]]$script:Bar = @($P.Violet, $P.Purple, $P.Crimson)

$script:LogoRows = @(
    '███████╗ ██████╗ █████╗ ██████╗ ██╗     ███████╗████████╗████████╗  ██╗ ██████╗ ',
    '██╔════╝██╔════╝██╔══██╗██╔══██╗██║     ██╔════╝╚══██╔══╝╚══██╔══╝ ███║██╔════╝ ',
    '███████╗██║     ███████║██████╔╝██║     █████╗     ██║      ██║    ╚██║███████╗ ',
    '╚════██║██║     ██╔══██║██╔══██╗██║     ██╔══╝     ██║      ██║     ██║██╔═══██╗',
    '███████║╚██████╗██║  ██║██║  ██║███████╗███████╗   ██║      ██║     ██║╚██████╔╝',
    '╚══════╝ ╚═════╝╚═╝  ╚═╝╚═╝  ╚═╝╚══════╝╚══════╝   ╚═╝      ╚═╝     ╚═╝ ╚═════╝ '
)

$script:Esc = [char]27
$script:Vt = $false
$script:Interactive = $true
$script:T0 = [Diagnostics.Stopwatch]::StartNew()
$script:Version = 'dev'
$script:AltScreen = $false

function Initialize-Ui([string]$CacheDir) {
    $script:Interactive = -not ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected)
    if (-not ('ScarlettUi.Canvas' -as [type])) {
        # Compiled once per source version into the package's cache; in memory when that fails.
        $sha = [BitConverter]::ToString((New-Object Security.Cryptography.SHA256Managed).ComputeHash([Text.Encoding]::UTF8.GetBytes($script:UiSource))).Replace('-', '').Substring(0, 12)
        $dll = if ($CacheDir) { Join-Path $CacheDir "ui-$sha.dll" } else { $null }
        try {
            if ($dll -and -not (Test-Path -LiteralPath $dll)) {
                New-Item -ItemType Directory -Force $CacheDir | Out-Null
                Add-Type -TypeDefinition $script:UiSource -OutputAssembly $dll -OutputType Library
            }
            if ($dll) { Add-Type -Path $dll } else { Add-Type -TypeDefinition $script:UiSource }
        } catch {
            if (-not ('ScarlettUi.Canvas' -as [type])) { Add-Type -TypeDefinition $script:UiSource }
        }
    }
    try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { }
    try { $Host.UI.RawUI.WindowTitle = 'Scarlett16' } catch { }
    if (-not $script:Interactive) { return }
    try {
        $out = [ScarlettUi.Con]::GetStdHandle(-11)
        $mode = 0
        if ([ScarlettUi.Con]::GetConsoleMode($out, [ref]$mode)) { $script:Vt = [ScarlettUi.Con]::SetConsoleMode($out, $mode -bor 0x4) }
    } catch { $script:Vt = $false }
    if ($script:Vt) {
        # The alternate screen, like a full-screen app; the shell's own screen comes back on exit.
        # Line wrap off (DECAWM): a terminal that reports its size a column off never scrolls the frame.
        # The terminal's own background (OSC 11) takes the bars' colour, so its padding and scrollbar track
        # around the frame match it and the app reaches the window's edges; OSC 111 gives the profile's back.
        [Console]::Out.Write("$Esc[?1049h$Esc[?25l$Esc[?7l$Esc]11;rgb:06/01/09$Esc\$Esc[2J")
        $script:AltScreen = $true
        try { [Console]::TreatControlCAsInput = $true } catch { }
    }
}

function Close-Ui {
    if ($script:AltScreen) {
        [Console]::Out.Write("$Esc[0m$Esc]111$Esc\$Esc[?7h$Esc[?25h$Esc[?1049l")
        $script:AltScreen = $false
        try { [Console]::TreatControlCAsInput = $false } catch { }
    }
}

# --- canvas and chrome ------------------------------------------------------------------------
function Get-Ms { $script:T0.ElapsedMilliseconds }

function New-Canvas {
    $w = 100; $h = 32
    if ($script:Interactive) { try { $w = [Console]::WindowWidth; $h = [Console]::WindowHeight } catch { } }
    $cv = New-Object ScarlettUi.Canvas($w, $h)
    $cv.Clear($P.BgTop, $P.BgBottom, $P.Text)
    $cv.Glow($P.Sun, $h * 0.95, 0.55)
    $cv.Stars($w * 31 + $h, [int]($w * $h / 90), (Get-Ms) / 1000.0, $P.Text)
    $cv
}

# A line of readouts, centred: the parts in grey, "//" between them in crimson.
function Draw-Readout($Cv, [int]$Y, [string[]]$Parts) {
    $sep = '  //  '
    $len = ($Parts | ForEach-Object { $_.Length } | Measure-Object -Sum).Sum + $sep.Length * ($Parts.Count - 1)
    $x = [int](($Cv.W - $len) / 2)
    for ($i = 0; $i -lt $Parts.Count; $i++) {
        if ($i -gt 0) { $x = $Cv.Text($x, $Y, $sep, $P.Crimson, -1, $true) }
        $x = $Cv.Text($x, $Y, $Parts[$i], $P.Dim, -1, $false)
    }
}

# Where things go for this window size.
function Get-Layout($Cv, [switch]$Compact) {
    $big = -not $Compact -and $Cv.W -ge 84 -and $Cv.H -ge 28
    $L = @{ Big = $big; W = $Cv.W; H = $Cv.H }
    if ($big) { $L.LogoY = 2; $L.TagY = 9; $L.DivY = 10; $L.BodyY = 12 }
    else { $L.LogoY = 2; $L.TagY = 3; $L.DivY = 4; $L.BodyY = 6 }
    $L.BodyH = $Cv.H - 2 - $L.BodyY
    $L.Animated = @(0) + @($L.LogoY..($L.LogoY + $(if ($big) { 5 } else { 0 }))) + @($L.DivY)
    $L
}

function Limit-Text([string]$Text, [int]$Max) {
    if ($Max -le 1) { return '' }
    if ($Text.Length -le $Max) { return $Text }
    [string][char]0x2026 + $Text.Substring($Text.Length - $Max + 1)
}

function Draw-Pill($Cv, [int]$X, [int]$Y, [string]$Text, [string]$State) {
    $bg = switch ($State) { 'ok' { $P.Ok } 'warn' { $P.Warn } 'err' { $P.Err } 'pink' { $P.Crimson } default { $P.Violet } }
    [void]$Cv.Text($X, $Y, " $Text ", $P.Ink, $bg, $true)
}

function Draw-Meter($Cv, [int]$X, [int]$Y, [int]$Width, [double]$Ratio, [string]$State = 'info') {
    $filled = [int][math]::Round($Width * [math]::Max(0.0, [math]::Min(1.0, [double]$Ratio)))
    for ($i = 0; $i -lt $Width; $i++) {
        if ($i -lt $filled) {
            $col = if ($State -eq 'err') { $P.Err } elseif ($State -eq 'warn') { $P.Warn } else { [ScarlettUi.Canvas]::Mix($script:Ramp, $i / [math]::Max(1, $Width - 1)) }
            $Cv.Put($X + $i, $Y, [char]0x2588, $col, -1, $false)
        } else {
            $Cv.Put($X + $i, $Y, [char]0x2591, $P.Faint, -1, $false)
        }
    }
}

function Draw-Keys($Cv, [int]$Y, [object[]]$Keys) {
    $x = 2
    foreach ($k in $Keys) {
        $x = $Cv.Text($x, $Y, " $($k[0]) ", $P.Text, $P.Key, $true)
        $x = $Cv.Text($x, $Y, " $($k[1])   ", $P.Dim, -1, $false)
    }
    $x
}

# Top bar, logo, tagline, divider and the key bar; time moves the colours.
function Draw-Chrome($Cv, $L, [object[]]$Keys) {
    $ms = Get-Ms
    $phase = ($ms % 9000) / 9000.0
    # top bar
    $Cv.Glass(0, 0, $Cv.W, 1, $P.Bar, 0.75)
    $pill = " $([char]0x25C6) SCARLETT16 "
    for ($i = 0; $i -lt $pill.Length; $i++) {
        $Cv.Put(1 + $i, 0, $pill[$i], $P.White, [ScarlettUi.Canvas]::Cyc($script:Cycle, $phase + $i / 40.0), $true)
    }
    $x = $Cv.Text(2 + $pill.Length, 0, ' GTX 16 EDITION', $P.Orchid, -1, $true)
    [void]$Cv.Text($x, 0, "  $([char]0x00B7)  $(T 'Xbox Series on PC' 'Xbox Series na PC')", $P.Dim, -1, $false)
    $clock = (Get-Date).ToString('HH:mm')
    $right = "$($script:Lang.ToUpperInvariant())  $([char]0x00B7)  $clock "
    [void]$Cv.Text($Cv.W - $right.Length - 1, 0, $right, $P.Text, -1, $false)
    $Cv.Put($Cv.W - $right.Length - 3, 0, [char]0x25CF, $(if (($ms / 500) % 2 -lt 1) { $P.Crimson } else { $P.Purple }), -1, $false)

    # logo
    if ($L.Big) {
        $lw = $script:LogoRows[0].Length
        $shine = (($ms % 4200) / 4200.0) * ($lw + 40) - 20
        $Cv.Logo([int](($Cv.W - $lw) / 2), $L.LogoY, $script:LogoRows, $script:Cycle, $phase, $shine)
        Draw-Readout $Cv $L.TagY @('GTX 16', "D3D12 $([char]0x00B7) SM 6.6", (T 'SOFTWARE RT' 'PROGRAMOWY RT'), "EN $([char]0x00B7) PL")
    } else {
        $word = 'S C A R L E T T  1 6'
        [void]$Cv.Grad([int](($Cv.W - $word.Length) / 2), $L.LogoY, $word, $script:Cycle, -$phase, 0.6 - $phase, -1, $true)
        Draw-Readout $Cv $L.TagY @('GTX 16', "EN $([char]0x00B7) PL")
    }
    # divider: a ruler that flows and fades out at both ends, a tick every 12 cells
    $dw = [math]::Min($Cv.W - 8, 96)
    $dx = [int](($Cv.W - $dw) / 2)
    for ($i = 0; $i -lt $dw; $i++) {
        $edge = [math]::Min($i, $dw - 1 - $i) / 10.0
        $col = [ScarlettUi.Canvas]::Blend($Cv.Bg[$L.DivY * $Cv.W + $dx + $i], [ScarlettUi.Canvas]::Cyc($script:Cycle, $i / [double]$dw - $phase * 2), [math]::Min(1.0, $edge))
        $tick = ($i - [int]($dw / 2)) % 12 -eq 0
        $Cv.Put($dx + $i, $L.DivY, $(if ($tick) { [char]0x252C } else { [char]0x2500 }), $col, -1, $tick)
    }
    # key bar
    $Cv.Glass(0, $Cv.H - 1, $Cv.W, 1, $P.Bar, 0.75)
    $keysEnd = Draw-Keys $Cv ($Cv.H - 1) $Keys
    $site = "v$($script:Version)  $([char]0x00B7)  github.com/13flixzy12/Scarlett16 "
    if ($Cv.W - $site.Length - 1 -gt $keysEnd + 2) { [void]$Cv.Text($Cv.W - $site.Length - 1, $Cv.H - 1, $site, $P.Faint, -1, $false) }
    elseif ($Cv.W - $script:Version.Length - 3 -gt $keysEnd + 2) { [void]$Cv.Text($Cv.W - $script:Version.Length - 3, $Cv.H - 1, "v$($script:Version)", $P.Faint, -1, $false) }
}

# A card titled like "┤ ◆ MENU ├" in its border, the border flowing, bright brackets at the corners.
function Draw-Card($Cv, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Title, [double]$Phase = 0) {
    $Cv.Card($X, $Y, $W, $H, $script:Cycle, $Phase, $P.Glass, 0.42)
    if ($Title) {
        $Cv.Put($X + 4, $Y, [char]0x2524, $Cv.Fg[$Y * $Cv.W + $X + 4], -1, $false)
        $Cv.Put($X + 5, $Y, ' ', -1, -1, $false)
        $Cv.Put($X + 6, $Y, [char]0x25C6, $P.Crimson, -1, $true)
        $end = $Cv.Text($X + 7, $Y, " $($Title.ToUpperInvariant()) ", $P.White, -1, $true)
        $Cv.Put($end, $Y, [char]0x251C, $Cv.Fg[$Y * $Cv.W + $end], -1, $false)
    }
}

function Write-Canvas($Cv, [int[]]$Rows) {
    if (-not $script:Vt) {
        if ($script:Interactive) { Clear-Host }
        Write-Host $Cv.Plain()
        return
    }
    # Synchronized update (DEC 2026): the terminal shows the frame only once it is complete; others ignore it.
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("$Esc[?2026h")
    if ($Rows) { foreach ($r in ($Rows | Sort-Object -Unique)) { [void]$sb.Append($Cv.Rows($r, $r)) } }
    else { [void]$sb.Append($Cv.Frame()) }
    [void]$sb.Append("$Esc[?2026l")
    [Console]::Out.Write($sb.ToString())
}

# --- the screen loop --------------------------------------------------------------------------
# $Draw: { param($cv, $L, $S) ... ; returns the content rows that move }.
# $OnKey: { param($key, $S) ... ; returns @{ Result = ... } to leave, anything else to stay }.
# Without a console (redirected), the frame is printed once and $S.Plain answers instead.
function Invoke-Screen([scriptblock]$Draw, [scriptblock]$OnKey, $S, [object[]]$Keys) {
    if (-not $script:Interactive) {
        $cv = New-Canvas; $L = Get-Layout $cv -Compact:([bool]$S.Compact)
        Draw-Chrome $cv $L $Keys
        [void](& $Draw $cv $L $S)
        Write-Host $cv.Plain()
        if ($S.Tick) { while ($true) { $r = & $S.Tick $S; if ($r -is [hashtable]) { return $r.Result }; Start-Sleep -Milliseconds 200 } }
        if ($S.Plain) { return (& $S.Plain $S) }
        return $null
    }
    $full = $true
    $size = ''
    $lastFull = 0
    while ($true) {
        if ((Get-Ms) - $lastFull -gt 1000) { $full = $true }
        $now = "$([Console]::WindowWidth)x$([Console]::WindowHeight)"
        if ($now -ne $size) { $size = $now; $full = $true; if ($script:Vt) { [Console]::Out.Write("$Esc[2J") } }
        $cv = New-Canvas; $L = Get-Layout $cv -Compact:([bool]$S.Compact)
        Draw-Chrome $cv $L $Keys
        $moving = @(& $Draw $cv $L $S)
        if ($full) { Write-Canvas $cv; $full = $false; $lastFull = Get-Ms }
        elseif ($script:Vt) { Write-Canvas $cv ([int[]](@($L.Animated) + $moving | ForEach-Object { [int]$_ } | Where-Object { $_ -ge 0 -and $_ -lt $cv.H })) }
        if ($S.Tick) { $r = & $S.Tick $S; if ($r -is [hashtable] -and $r.ContainsKey('Result')) { return $r.Result } }
        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'C' -and ($k.Modifiers -band [ConsoleModifiers]::Control)) { return '__quit__' }
            $r = & $OnKey $k $S
            if ($r -is [hashtable] -and $r.ContainsKey('Result')) { return $r.Result }
            $full = $true
            continue
        }
        if (-not $script:Vt) {
            # No animation without virtual-terminal support: wait for a key.
            while (-not [Console]::KeyAvailable) { Start-Sleep -Milliseconds 50 }
            continue
        }
        Start-Sleep -Milliseconds $(if ($S.Sleep) { $S.Sleep } else { 40 })
    }
}

# --- building blocks for screens --------------------------------------------------------------
# The body's columns: a main card and a side card side by side, or one card when the window is narrow.
function Get-Columns($L) {
    $gap = 3
    if ($L.W -ge 105) {
        $total = [math]::Min($L.W - 8, 150)
        $main = [int]($total * 0.5)
        $side = $total - $main - $gap
        $x = [int](($L.W - $total) / 2)
        @{ Two = $true; MainX = $x; MainW = $main; SideX = $x + $main + $gap; SideW = $side }
    } else {
        $w = [math]::Min($L.W - 4, 64)
        @{ Two = $false; MainX = [int](($L.W - $w) / 2); MainW = $w; SideX = 0; SideW = 0 }
    }
}

function Get-Phase { ((Get-Ms) % 7000) / 7000.0 }

# Menu items inside a card; the chosen one sits on a moving gradient bar. Returns that row.
function Draw-MenuItems($Cv, [int]$X, [int]$Y, [int]$W, [object[]]$Items, [int]$Selected) {
    $phase = Get-Phase
    $row = -1
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $ry = $Y + $i
        $num = '{0:00}' -f ($i + 1)
        $label = [string]$Items[$i].Label
        $hint = if ($Items[$i].Hint) { [string]$Items[$i].Hint } else { '' }
        $hint = Limit-Text $hint ([math]::Max(0, $W - $label.Length - 12))
        if ($i -eq $Selected) {
            $row = $ry
            $Cv.BgGrad($X, $ry, $W, $script:Cycle, -$phase, 0.45, 0.80)
            $Cv.Put($X, $ry, [char]0x258C, $P.Scarlet, -1, $true)
            [void]$Cv.Text($X + 2, $ry, $num, $P.White, -1, $true)
            [void]$Cv.Text($X + 6, $ry, $label, $P.White, -1, $true)
            [void]$Cv.Text($X + $W - $hint.Length - 2, $ry, $hint, $P.White, -1, $false)
            $Cv.Put($X + $W - 1, $ry, [char]0x25B8, $P.White, -1, $true)
        } else {
            [void]$Cv.Text($X + 2, $ry, $num, $P.Faint, -1, $false)
            [void]$Cv.Text($X + 6, $ry, $label, $P.Text, -1, $false)
            [void]$Cv.Text($X + $W - $hint.Length - 2, $ry, $hint, $P.Dim, -1, $false)
        }
    }
    $row
}

# Wraps text to a width, for description cards.
function Split-Words([string]$Text, [int]$Width) {
    $lines = New-Object Collections.ArrayList
    foreach ($para in ($Text -split "`n")) {
        $line = ''
        foreach ($word in ($para -split ' ')) {
            if (($line + ' ' + $word).Trim().Length -gt $Width) { [void]$lines.Add($line); $line = $word }
            else { $line = ($line + ' ' + $word).Trim() }
        }
        [void]$lines.Add($line)
    }
    , $lines.ToArray()
}

# Rows: @{ Label; Value; State; Meter (0-1, optional) }. Returns the next free row.
function Draw-InfoRows($Cv, [int]$X, [int]$Y, [int]$W, [object[]]$Rows) {
    $y = $Y
    foreach ($r in $Rows) {
        if ($null -eq $r) { $y++; continue }
        $pillText = switch ($r.State) { 'ok' { 'OK' } 'warn' { T 'CHECK' 'UWAGA' } 'err' { T 'FIX' 'BŁĄD' } default { '' } }
        [void]$Cv.Text($X, $y, [string]$r.Label, $P.Dim, -1, $false)
        if ($pillText) { Draw-Pill $Cv ($X + $W - $pillText.Length - 2) $y $pillText $r.State }
        $vx = $X + 16
        $vw = $W - 16 - $(if ($pillText) { $pillText.Length + 3 } else { 0 })
        if ($null -ne $r.Meter) {
            $mw = [math]::Max(6, [math]::Min(14, $vw - ([string]$r.Value).Length - 2))
            Draw-Meter $Cv $vx $y $mw $r.Meter $r.State
            [void]$Cv.Text($vx + $mw + 2, $y, (Limit-Text ([string]$r.Value) ($vw - $mw - 2)), $P.Text, -1, $false)
        } else {
            [void]$Cv.Text($vx, $y, (Limit-Text ([string]$r.Value) $vw), $P.Text, -1, $false)
        }
        $y++
    }
    $y
}

# Messages: @{ State; Text }, wrapped. Returns the next free row.
function Draw-Messages($Cv, [int]$X, [int]$Y, [int]$W, [object[]]$Messages, [int]$MaxY = 100000) {
    $y = $Y
    foreach ($m in $Messages) {
        if ($null -eq $m) { $y++; continue }
        $icon, $col = switch ($m.State) {
            'ok' { [char]0x221A, $P.Ok } 'warn' { '!', $P.Warn } 'err' { [char]0x00D7, $P.Err }
            'hint' { [char]0x00B7, $P.Faint } default { [char]0x25C6, $P.Orchid }
        }
        $first = $true
        foreach ($line in (Split-Words ([string]$m.Text) ($W - 3))) {
            if ($y -gt $MaxY) { break }
            if ($first) { $Cv.Put($X, $y, $icon, $col, -1, $true); $first = $false }
            [void]$Cv.Text($X + 2, $y, $line, $(if ($m.State -eq 'hint') { $P.Dim } else { $P.Text }), -1, $false)
            $y++
        }
    }
    $y
}

# A step bar for the setup: done steps glow, the current one pulses.
function Draw-Stepper($Cv, [int]$Y, [string[]]$Labels, [int]$Current) {
    $n = $Labels.Count
    $seg = [math]::Max(12, [math]::Min(20, [int](($Cv.W - 10) / $n)))
    $total = $seg * ($n - 1) + 1
    $x0 = [int](($Cv.W - $total) / 2)
    $pulse = 0.5 + 0.5 * [math]::Sin((Get-Ms) / 220.0)
    # No background stars between the step labels.
    for ($xx = 0; $xx -lt $Cv.W; $xx++) { $Cv.Put($xx, $Y, ' ', -1, -1, $false); $Cv.Put($xx, $Y + 1, ' ', -1, -1, $false) }
    for ($i = 0; $i -lt $n; $i++) {
        $x = $x0 + $i * $seg
        if ($i -lt $n - 1) {
            for ($j = 1; $j -lt $seg; $j++) {
                $col = if ($i -lt $Current) { [ScarlettUi.Canvas]::Mix($script:Ramp, ($i * $seg + $j) / [double]$total) } else { $P.Faint }
                $Cv.Put($x + $j, $Y, [char]0x2501, $col, -1, $false)
            }
        }
        if ($i -lt $Current) { $Cv.Put($x, $Y, [char]0x25CF, [ScarlettUi.Canvas]::Mix($script:Ramp, $i * $seg / [double]$total), -1, $true) }
        elseif ($i -eq $Current) { $Cv.Put($x, $Y, [char]0x25C9, [ScarlettUi.Canvas]::Blend($P.Crimson, $P.White, $pulse * 0.6), -1, $true) }
        else { $Cv.Put($x, $Y, [char]0x25CB, $P.Faint, -1, $false) }
        $label = $Labels[$i]
        $lx = [math]::Max(0, $x - [int]($label.Length / 2))
        [void]$Cv.Text($lx, $Y + 1, $label, $(if ($i -eq $Current) { $P.White } elseif ($i -lt $Current) { $P.Text } else { $P.Faint }), -1, ($i -eq $Current))
    }
}

# --- ready-made screens -----------------------------------------------------------------------
# A menu with an optional side card that follows the highlighted item.
# Items: @{ Label; Hint; Desc }. Side: { param($cv, $x, $y, $w, $h, $item) }. Above: { param($cv, $L, $y) ; returns the next free row }.
# Returns the index, -1 for Esc, '__quit__' for Ctrl+C.
function Read-UiMenu([string]$Title, [object[]]$Items, [int]$Selected = 0, [scriptblock]$Side, [string]$SideTitle, [scriptblock]$Above, [scriptblock]$Footer) {
    $S = @{ Title = $Title; Items = $Items; Sel = [math]::Max(0, [math]::Min($Selected, $Items.Count - 1)); Side = $Side; SideTitle = $SideTitle; Above = $Above; Footer = $Footer }
    $S.Plain = {
        param($S)
        for ($i = 0; $i -lt $S.Items.Count; $i++) { Write-Host ("   [{0}] {1}" -f ($i + 1), $S.Items[$i].Label) }
        $a = Read-Host '   >'
        $n = 0
        if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $S.Items.Count) { $n - 1 } else { -1 }
    }
    $keys = @(@("$([char]0x2191)$([char]0x2193)", (T 'move' 'wybór')), @('ENTER', (T 'select' 'zatwierdź')), @('1-9', (T 'quick pick' 'szybki wybór')), @('ESC', (T 'back' 'wstecz')))
    Invoke-Screen -Keys $keys -S $S -Draw {
        param($cv, $L, $S)
        $y = $L.BodyY
        if ($S.Above) { $y = & $S.Above $cv $L $y }
        $cols = Get-Columns $L
        # Tall windows: the cards keep a comfortable height and sit a little above the middle of the space.
        $room = $L.H - 2 - $y
        $h = [math]::Min($room, [math]::Max($S.Items.Count + 9, 19))
        $y += [int](($room - $h) / 3)
        $phase = Get-Phase
        Draw-Card $cv $cols.MainX $y $cols.MainW $h $S.Title $phase
        $row = Draw-MenuItems $cv ($cols.MainX + 2) ($y + 2) ($cols.MainW - 4) $S.Items $S.Sel
        if ($S.Footer -and $h -ge $S.Items.Count + 7) { & $S.Footer $cv ($cols.MainX + 4) ($y + $h - 3) ($cols.MainW - 8) }
        $bottom = $y + $h - 1
        if ($cols.Two -and $S.Side) {
            $sh = $h
            Draw-Card $cv $cols.SideX $y $cols.SideW $sh $S.SideTitle ($phase + 0.5)
            & $S.Side $cv ($cols.SideX + 3) ($y + 2) ($cols.SideW - 6) ($sh - 3) $S.Items[$S.Sel]
            $bottom = [math]::Max($bottom, $y + $sh - 1)
        }
        # Card borders flow, so every row they cover moves.
        @($row) + @($y..$bottom)
    } -OnKey {
        param($k, $S)
        $n = $S.Items.Count
        switch ($k.Key) {
            'UpArrow' { $S.Sel = ($S.Sel - 1 + $n) % $n }
            'DownArrow' { $S.Sel = ($S.Sel + 1) % $n }
            'Home' { $S.Sel = 0 }
            'End' { $S.Sel = $n - 1 }
            'Enter' { return @{ Result = $S.Sel } }
            'Escape' { return @{ Result = -1 } }
            default {
                $d = 0
                if ([int]::TryParse([string]$k.KeyChar, [ref]$d) -and $d -ge 1 -and $d -le $n) { return @{ Result = ($d - 1) } }
            }
        }
    }
}

# A text field with a blinking caret. Returns the text, or $null for Esc.
function Read-UiText([string]$Title, [string]$Prompt, [string[]]$Hints, [string]$Default, [scriptblock]$Above, [string]$Problem) {
    $S = @{ Text = ''; Title = $Title; Prompt = $Prompt; Hints = @($Hints); Default = $Default; Above = $Above; Problem = $Problem }
    $S.Plain = { param($S) $a = Read-Host "   $($S.Prompt)"; if (-not $a) { $S.Default } else { $a.Trim().Trim('"') } }
    $keys = @(@('ENTER', (T 'confirm' 'zatwierdź')), @('ESC', (T 'back' 'wstecz')), @('CTRL+V', (T 'paste' 'wklej')))
    Invoke-Screen -Keys $keys -S $S -Draw {
        param($cv, $L, $S)
        $y = $L.BodyY
        if ($S.Above) { $y = & $S.Above $cv $L $y }
        $w = [math]::Min($L.W - 6, 84)
        $x = [int](($L.W - $w) / 2)
        $h = [math]::Max(8, [math]::Min(10 + $S.Hints.Count, $L.H - 2 - $y))
        $phase = Get-Phase
        Draw-Card $cv $x $y $w $h $S.Title $phase
        [void]$cv.Text($x + 3, $y + 2, $S.Prompt, $P.Text, -1, $true)
        # the field: a dark well with its own flowing border
        $fy = $y + 3
        $cv.Card($x + 3, $fy, $w - 6, 3, $script:Bar, $phase * 2, $P.Field, 0.7)
        $room = $w - 12
        $text = Limit-Text $S.Text $room
        if (-not $S.Text -and $S.Default) { [void]$cv.Text($x + 5, $fy + 1, (Limit-Text $S.Default $room), $P.Faint, -1, $false) }
        else { [void]$cv.Text($x + 5, $fy + 1, $text, $P.White, -1, $false) }
        $cx = $x + 5 + $text.Length
        if (((Get-Ms) / 530) % 2 -lt 1) { $cv.Put($cx, $fy + 1, [char]0x2588, $P.Crimson, -1, $false) }
        $msgs = @()
        if ($S.Problem) { $msgs += @{ State = 'err'; Text = $S.Problem } }
        foreach ($hint in $S.Hints) { if ($hint) { $msgs += @{ State = 'hint'; Text = $hint } } }
        [void](Draw-Messages $cv ($x + 3) ($fy + 4) ($w - 6) $msgs)
        @($y..($y + $h - 1))
    } -OnKey {
        param($k, $S)
        switch ($k.Key) {
            'Enter' { $v = $S.Text.Trim().Trim('"'); if (-not $v) { $v = $S.Default }; return @{ Result = $v } }
            'Escape' { return @{ Result = $null } }
            'Backspace' { if ($S.Text.Length) { $S.Text = $S.Text.Substring(0, $S.Text.Length - 1) } }
            default {
                if ($k.Key -eq 'V' -and ($k.Modifiers -band [ConsoleModifiers]::Control)) {
                    try { Add-Type -AssemblyName System.Windows.Forms; $S.Text += [Windows.Forms.Clipboard]::GetText() } catch { }
                } elseif ([int]$k.KeyChar -ge 32) { $S.Text += $k.KeyChar }
            }
        }
    }
}

# Rows and messages in a card; any key closes it.
function Show-UiInfo([string]$Title, [object[]]$Rows, [object[]]$Messages, [string]$Prompt, [scriptblock]$Above) {
    $S = @{ Title = $Title; Rows = @($Rows | Where-Object { $_ }); Messages = @($Messages | Where-Object { $_ }); Above = $Above }
    $S.Plain = { param($S) [void](Read-Host "   $(T 'Enter: continue' 'Enter: dalej')") }
    if (-not $Prompt) { $Prompt = T 'continue' 'dalej' }
    $keys = @(, @((T 'ANY KEY' 'DOWOLNY KLAWISZ'), $Prompt))
    [void](Invoke-Screen -Keys $keys -S $S -Draw {
        param($cv, $L, $S)
        $y = $L.BodyY
        if ($S.Above) { $y = & $S.Above $cv $L $y }
        $w = [math]::Min($L.W - 6, 84)
        $x = [int](($L.W - $w) / 2)
        $inner = $w - 6
        $lines = $S.Rows.Count
        foreach ($m in $S.Messages) { $lines += (Split-Words ([string]$m.Text) ($inner - 3)).Count }
        if ($S.Rows.Count -and $S.Messages.Count) { $lines++ }
        $h = [math]::Max(4, [math]::Min($lines + 4, $L.H - 2 - $y))
        Draw-Card $cv $x $y $w $h $S.Title (Get-Phase)
        $yy = $y + 2
        if ($S.Rows.Count) { $yy = (Draw-InfoRows $cv ($x + 3) $yy $inner $S.Rows) + 1 }
        if ($S.Messages.Count) { [void](Draw-Messages $cv ($x + 3) $yy $inner $S.Messages) }
        @($y..($y + $h - 1))
    } -OnKey { param($k, $S) @{ Result = $true } })
}

# While a background job runs (a download, say): a card with a line of text and, when Progress gives a
# ratio from 0 to 1, a meter. Returns the job's output; a job that failed throws its first error.
function Wait-UiJob([System.Management.Automation.Job]$Job, [string]$Title, [string]$Text, [scriptblock]$Progress) {
    $S = @{ Job = $Job; Title = $Title; Text = $Text; Progress = $Progress; Sleep = 120 }
    $S.Tick = { param($S) if ($S.Job.State -notin 'NotStarted', 'Running') { @{ Result = $true } } }
    $keys = @(, @('...', (T 'please wait' 'proszę czekać')))
    [void](Invoke-Screen -Keys $keys -S $S -Draw {
        param($cv, $L, $S)
        $w = [math]::Min($L.W - 6, 84)
        $x = [int](($L.W - $w) / 2)
        $y = $L.BodyY + [int](($L.H - $L.BodyY - 9) / 3)
        Draw-Card $cv $x $y $w 7 $S.Title (Get-Phase)
        [void](Draw-Messages $cv ($x + 3) ($y + 2) ($w - 6) @(@{ State = 'info'; Text = $S.Text }))
        $ratio = $null
        if ($S.Progress) { try { $ratio = & $S.Progress } catch { } }
        if ($null -ne $ratio) {
            $r = [math]::Max(0.0, [math]::Min(1.0, [double]$ratio))
            Draw-Meter $cv ($x + 3) ($y + 4) ($w - 14) $r 'info'
            [void]$cv.Text($x + $w - 9, $y + 4, ('{0,4}%' -f [int]($r * 100)), $P.Text, -1, $false)
        }
        @($y..($y + 6))
    } -OnKey { param($k, $S) })
    $out = Receive-Job -Job $Job -ErrorAction SilentlyContinue -ErrorVariable failed
    $state = $Job.State
    Remove-Job -Job $Job -Force
    if ($state -eq 'Failed' -or $failed) { throw $(if ($failed) { $failed[0].Exception } else { "the job ended as $state" }) }
    $out
}

# While a process runs: a card with what was started and a neon pulse with the clock.
# --- the game screen ---------------------------------------------------------------------------
function Format-Num([double]$Value, [string]$Format = '0.0') { $Value.ToString($Format, [Globalization.CultureInfo]::InvariantCulture) }

# key=value lines the engine writes twice a second (LARP_LIVE_STATS); $null while there are none.
function Read-LiveStats([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
        try { $text = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() }
    } catch { return $null }
    $h = @{}
    foreach ($line in $text -split "`n") {
        $i = $line.IndexOf('=')
        if ($i -gt 0) { $h[$line.Substring(0, $i)] = $line.Substring($i + 1).Trim() }
    }
    if ($h.Count) { $h } else { $null }
}

# A label, a bar and a value on one row of a card.
function Draw-LiveRow($Cv, [int]$X, [int]$Y, [int]$W, [string]$Label, $Ratio, [string]$Value, [string]$State = 'info') {
    [void]$Cv.Text($X, $Y, $Label, $P.Dim, -1, $false)
    $vx = $X + 13
    $vw = $W - 13
    $col = switch ($State) { 'warn' { $P.Warn } 'err' { $P.Err } 'ok' { $P.Ok } default { $P.Text } }
    if ($null -ne $Ratio) {
        $bw = [math]::Max(6, [math]::Min(16, $vw - 24))
        $solid = switch ($State) { 'warn' { $P.Warn } 'err' { $P.Err } default { -1 } }
        $Cv.Bar($vx, $Y, $bw, [double]$Ratio, $script:Ramp, $solid, $P.Faint)
        [void]$Cv.Text($vx + $bw + 2, $Y, (Limit-Text $Value ($vw - $bw - 2)), $col, -1, $false)
    } else {
        [void]$Cv.Text($vx, $Y, (Limit-Text $Value $vw), $col, -1, $false)
    }
}

# One log line: its time, level and short source, then the message; lines without that form dim.
# Text cut at its end to fit, with an ellipsis.
function Limit-End([string]$Text, [int]$Max) {
    if ($Max -le 1) { return '' }
    if ($Text.Length -le $Max) { return $Text }
    $Text.Substring(0, $Max - 1) + [char]0x2026
}

function Draw-LogLine($Cv, [int]$X, [int]$Y, [int]$W, [string]$Line) {
    if ($Line -match '^\d{4}-\d\d-\d\d (\d\d:\d\d:\d\d)\s+(TRACE|DEBUG|INFO|WARN|ERROR)\s+([\w:]+):\s?(.*)$') {
        $lvl = $Matches[2]
        $lc = switch ($lvl) { 'ERROR' { $P.Err } 'WARN' { $P.Warn } 'INFO' { $P.Orchid } default { $P.Faint } }
        $mc = switch ($lvl) { 'ERROR' { $P.Err } 'WARN' { $P.Text } 'INFO' { $P.Text } default { $P.Dim } }
        $msg = $Matches[4]
        $cx = $Cv.Text($X, $Y, $Matches[1], $P.Faint, -1, $false)
        $cx = $Cv.Text($cx + 1, $Y, $lvl.PadRight(5), $lc, -1, $true)
        $src = ($Matches[3] -split '::')[-1]
        if ($src.Length -gt 10) { $src = $src.Substring(0, 10) }
        $cx = $Cv.Text($cx + 1, $Y, $src, $P.Purple, -1, $false)
        [void]$Cv.Text($cx + 1, $Y, (Limit-End $msg ($X + $W - $cx - 1)), $mc, -1, $false)
    } else {
        [void]$Cv.Text($X, $Y, (Limit-End $Line.Trim() $W), $P.Dim, -1, $false)
    }
}

# While the game runs: the frame rate in big digits with its graph, the PC's resources and the game's log,
# live. $Live: @{ Stats = <LARP_LIVE_STATS file>; Logs = @(<logs>); Summary = <one line> }.
function Wait-UiProcess([System.Diagnostics.Process]$Process, [string]$Title, [object[]]$Rows, [string]$Label, [hashtable]$Live) {
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $S = @{
        Title = $Title; Rows = @($Rows); Label = $Label; Process = $Process; Start = Get-Date; Live = $Live
        Compact = $true; Sleep = 80; Stats = $null; StatsAt = 0; Fps = New-Object 'System.Collections.Generic.List[double]'
        Lines = $lines; Tails = @(); Smi = $null; Gpu = $null; LastRun = -1
    }
    if ($Live) {
        $S.Tails = @($Live.Logs | ForEach-Object { New-Object ScarlettUi.Tail($_, $lines) })
        $smi = Get-Command nvidia-smi.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($smi) { $S.Smi = New-Object ScarlettUi.Smi; if (-not $S.Smi.Start($smi.Source)) { $S.Smi = $null } }
    }
    $S.Tick = {
        param($S)
        if ($S.Process.HasExited) { return @{ Result = $true } }
        $ms = Get-Ms
        if ($ms - $S.StatsAt -lt 500) { return }
        $S.StatsAt = $ms
        foreach ($t in $S.Tails) { [void]$t.Poll() }
        if ($S.Live) {
            $st = Read-LiveStats $S.Live.Stats
            if ($st -and $st.running_s -ne $S.LastRun) {
                $S.LastRun = $st.running_s
                $S.Stats = $st
                $S.Fps.Add([double]$st.fps)
                if ($S.Fps.Count -gt 400) { $S.Fps.RemoveAt(0) }
            }
        }
        if ($S.Smi -and $S.Smi.Last) {
            $v = @($S.Smi.Last -split ',' | ForEach-Object { $_.Trim() })
            if ($v.Count -ge 7) { $S.Gpu = @{ Util = $v[0]; Temp = $v[1]; Power = $v[2]; Clock = $v[3]; Used = $v[4]; Total = $v[5]; Fan = $v[6] } }
        }
        $null
    }
    $keys = @(@('ALT+TAB', (T 'back to the game' 'powrót do gry')), @('F9', (T 'in-game stats' 'statystyki w grze')), @('F10', (T 'in-game settings' 'ustawienia w grze')))
    try {
        [void](Invoke-Screen -Keys $keys -S $S -Draw {
            param($cv, $L, $S)
            $y = $L.BodyY
            $phase = Get-Phase
            $c = Get-Columns $L
            $st = $S.Stats
            $num = { param($k) if ($st -and $st.ContainsKey($k) -and $st[$k] -ne '') { [double]$st[$k] } else { $null } }
            $topH = [math]::Min(14, [math]::Max(8, $L.H - 2 - $y - 7))

            # performance
            $pw = if ($c.Two) { $c.MainW } else { $L.W - 4 }
            $px = if ($c.Two) { $c.MainX } else { 2 }
            Draw-Card $cv $px $y $pw $topH $S.Title $phase
            $ix = $px + 3; $iw = $pw - 6
            $clock = '{0:hh\:mm\:ss}' -f ((Get-Date) - $S.Start)
            [void]$cv.Text($px + $pw - 3 - $clock.Length, $y, " $clock ", $P.Orchid, -1, $true)
            $fps = & $num 'fps'
            if ($null -eq $fps) {
                # No figures yet: the game is still starting.
                $ms = Get-Ms
                for ($i = 0; $i -lt $iw; $i++) {
                    $glow = 0.5 + 0.5 * [math]::Sin(($i - $ms / 45.0) / 4.0)
                    $ch = if ($glow -gt 0.7) { [char]0x2588 } elseif ($glow -gt 0.4) { [char]0x2593 } elseif ($glow -gt 0.2) { [char]0x2592 } else { [char]0x2591 }
                    $cv.Put($ix + $i, $y + 3, $ch, [ScarlettUi.Canvas]::Cyc($script:Cycle, $i / [double]$iw - $ms / 3000.0), -1, $false)
                }
                [void]$cv.Text($ix, $y + 5, (T 'Starting: the figures appear with the first frame.' 'Start: liczby pojawią się z pierwszą klatką.'), $P.White, -1, $true)
                [void]$cv.Text($ix, $y + 6, (Limit-Text $S.Label $iw), $P.Dim, -1, $false)
            } else {
                $end = $cv.Big($ix, $y + 2, (Format-Num $fps '0'), $script:Cycle, $phase)
                $tx = [math]::Max($end + 1, $ix + 14)
                [void]$cv.Text($tx, $y + 2, 'FPS', $P.Dim, -1, $true)
                $fm = & $num 'frame_ms'
                if ($null -ne $fm) { [void]$cv.Text($tx, $y + 3, "$(Format-Num $fm '0.0') ms", $P.White, -1, $true) }
                $shown = & $num 'shown_fps'
                if ($null -ne $shown) { [void]$cv.Text($tx, $y + 4, "$(T 'shown' 'na ekranie') $(Format-Num $shown '0')", $P.Ok, -1, $false) }
                $low = { param($k) $v = & $num $k; if ($null -ne $v -and $v -gt 0) { "$(Format-Num (1000 / $v) '0') fps  $(Format-Num $v '0.0') ms" } else { '-' } }
                $ry = $y + 6
                Draw-LiveRow $cv $ix $ry $iw '1% low' $null (& $low 'low1_ms')
                Draw-LiveRow $cv $ix ($ry + 1) $iw '0.1% low' $null (& $low 'low01_ms')
                $lg = & $num 'longest_ms'
                Draw-LiveRow $cv $ix ($ry + 2) $iw (T 'longest' 'najdłuższa') $null $(if ($null -ne $lg) { "$(Format-Num $lg '0.0') ms" } else { '-' }) $(if ($lg -gt 100) { 'warn' } else { 'info' })
                $gh = $topH - 11
                if ($gh -ge 1) {
                    $vals = $S.Fps.ToArray()
                    $top = [math]::Max(30.0, ($vals | Measure-Object -Maximum).Maximum * 1.1)
                    $cv.Spark($ix, $ry + 3 + 1, $iw, $gh, $vals, $top, $script:Ramp, $P.Faint)
                    [void]$cv.Text($ix + $iw - 9, $ry + 3, (Format-Num $top '0').PadLeft(4) + ' fps', $P.Faint, -1, $false)
                }
            }

            # resources
            if ($c.Two) {
                $sx = $c.SideX; $sw = $c.SideW
                Draw-Card $cv $sx $y $sw $topH (T 'Resources' 'Zasoby') ($phase + 0.3)
                $ix = $sx + 3; $iw = $sw - 6; $ry = $y + 2
                $g = $S.Gpu
                $busy = & $num 'gpu_busy'
                if ($null -eq $busy -and $g) { $busy = [double]$g.Util }
                if ($null -ne $busy) { Draw-LiveRow $cv $ix $ry $iw 'GPU' ($busy / 100) "$(Format-Num $busy '0') %"; $ry++ }
                if ($g) {
                    $parts = @("$($g.Temp)$([char]0x00B0)C")
                    if ($g.Power -match '^[\d.]+$') { $parts += "$(Format-Num ([double]$g.Power) '0') W" }
                    if ($g.Clock -match '^\d+$') { $parts += "$($g.Clock) MHz" }
                    if ($g.Fan -match '^\d+$') { $parts += "$(T 'fan' 'went.') $($g.Fan)%" }
                    while ($parts.Count -gt 1 -and ($parts -join '   ').Length -gt $iw - 13) { $parts = @($parts[0..($parts.Count - 2)]) }
                    $temp = [double]($g.Temp -replace '[^\d.]', '')
                    Draw-LiveRow $cv $ix $ry $iw (T 'GPU card' 'Karta') $null ($parts -join '   ') $(if ($temp -ge 83) { 'warn' } else { 'info' }); $ry++
                }
                $vu = & $num 'vram_used_gb'; $vb = & $num 'vram_budget_gb'
                if ($null -eq $vu -and $g -and $g.Used -match '^\d+$') { $vu = [double]$g.Used / 1024; $vb = [double]$g.Total / 1024 }
                if ($null -ne $vu -and $vb) { Draw-LiveRow $cv $ix $ry $iw 'VRAM' ($vu / $vb) "$(Format-Num $vu) / $(Format-Num $vb) GB" $(if ($vu -gt $vb) { 'warn' } else { 'info' }); $ry++ }
                $cpu = & $num 'cpu'; $pc = & $num 'cpu_pc'
                if ($null -ne $cpu) { Draw-LiveRow $cv $ix $ry $iw 'CPU' ($pc / 100) "$(T 'game' 'gra') $(Format-Num $cpu '0') %  $([char]0x00B7)  PC $(Format-Num $pc '0') %" $(if ($pc -ge 90) { 'warn' } else { 'info' }); $ry++ }
                $th = & $num 'cpu_thread'
                if ($null -ne $th) { Draw-LiveRow $cv $ix $ry $iw (T 'busiest thr.' 'wątek max') ($th / 100) "$(Format-Num $th '0') %" $(if ($th -ge 90) { 'warn' } else { 'info' }); $ry++ }
                $mem = [ScarlettUi.Sys]::Memory()
                $ram = & $num 'ram_gb'
                if ($mem) { Draw-LiveRow $cv $ix $ry $iw 'RAM' ($mem[1] / $mem[0]) "$(Format-Num $mem[1]) / $(Format-Num $mem[0]) GB" $(if ($mem[1] / $mem[0] -gt 0.92) { 'warn' } else { 'info' }); $ry++ }
                if ($null -ne $ram) { Draw-LiveRow $cv $ix $ry $iw (T 'RAM game' 'RAM gry') $null "$(Format-Num $ram) GB"; $ry++ }
                $pl = & $num 'pipelines'
                if ($null -ne $pl -and $ry -lt $y + $topH - 1) {
                    $comp = & $num 'compiling'; $q = & $num 'queued'
                    $txt = "$(Format-Num $pl '0')"
                    if ($comp -gt 0 -or $q -gt 0) { $txt += "  $([char]0x00B7)  $(T 'compiling' 'kompiluje') $(Format-Num $comp '0'), $(T 'queued' 'w kolejce') $(Format-Num $q '0')" }
                    Draw-LiveRow $cv $ix $ry $iw 'Pipelines' $null $txt $(if ($comp -gt 0 -or $q -gt 0) { 'warn' } else { 'info' }); $ry++
                }
                if ($st -and $st.render -and $ry -lt $y + $topH - 1) { Draw-LiveRow $cv $ix $ry $iw 'Render' $null "$($st.render) $([char]0x2192) $($st.output)"; $ry++ }
                if (-not $st -and -not $g -and -not $mem) { [void]$cv.Text($ix, $ry, (T 'Waiting for the game…' 'Czekam na grę…'), $P.Dim, -1, $false) }
            }

            # log
            $ly = $y + $topH + 1
            $lh = $L.H - 1 - $ly
            if ($lh -ge 4) {
                $lx = if ($c.Two) { $c.MainX } else { 2 }
                $lw = if ($c.Two) { $c.SideX + $c.SideW - $c.MainX } else { $L.W - 4 }
                Draw-Card $cv $lx $ly $lw $lh (T 'Game log' 'Log gry') ($phase + 0.6)
                if ($S.Live -and $S.Live.Summary) {
                    $sum = " $(Limit-Text $S.Live.Summary ($lw - 20)) "
                    [void]$cv.Text($lx + $lw - 2 - $sum.Length, $ly, $sum, $P.Dim, -1, $false)
                }
                $n = $lh - 2
                $all = $S.Lines
                $from = [math]::Max(0, $all.Count - $n)
                for ($i = $from; $i -lt $all.Count; $i++) { Draw-LogLine $cv ($lx + 2) ($ly + 1 + $i - $from) ($lw - 4) $all[$i] }
                if ($all.Count -eq 0) { [void]$cv.Text($lx + 2, $ly + 1, (T 'No lines yet.' 'Jeszcze nic.'), $P.Faint, -1, $false) }
            }
            @($L.BodyY..($L.H - 2))
        } -OnKey { param($k, $S) $null })
    } finally {
        if ($S.Smi) { $S.Smi.Stop() }
    }
}
