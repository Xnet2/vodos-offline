// VODOS-Setup.exe — מתקין את "VODOS לנגן" במחשב מקובץ אחד: התוכנה ו-Node.js נמצאים בתוכו (payload.zip),
// אז לא צריך לחלץ כלום, לא צריך אינטרנט בהתקנה, ולא צריך הרשאות מנהל.
// עושה בדיוק מה ש-install.cmd עושה: %LOCALAPPDATA%\VODOS-M36\app, הפעלה עם Windows, קיצור בשולחן העבודה.
// נבנה עם המהדר שמגיע עם Windows (C# 5) — ראו build.ps1
//   VODOS-Setup.exe /extract <תיקייה>   → רק מחלץ את הקבצים לתיקייה (לבדיקה), בלי להתקין
using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.IO.Compression;
using System.Management;
using System.Net;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

public static class Program {
  [STAThread]
  public static int Main(string[] args) {
    if (args.Length == 2 && args[0] == "/extract") {
      try { Installer.Extract(args[1], null); return 0; } catch (Exception) { return 1; }
    }
    bool first;
    using (new Mutex(true, "VODOS-Setup", out first)) {
      if (!first) return 0;
      Application.EnableVisualStyles();
      Application.Run(new SetupForm());
    }
    return 0;
  }
}

public static class Installer {
  public const string Url = "http://127.0.0.1:47800/";
  public static string Dest { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"VODOS-M36\app"); } }
  public static bool Installed { get { return File.Exists(Path.Combine(Dest, "sync.mjs")); } }
  public static Stream Resource(string name) { return Assembly.GetExecutingAssembly().GetManifestResourceStream(name); }

  // progress: 0..100 וטקסט קצר
  public static void Install(Action<int, string> progress) {
    progress(3, "סוגר את הגרסה הקודמת…");
    StopRunning();
    progress(8, "מעתיק את התוכנה…");
    Extract(Dest, delegate(int p) { progress(8 + p * 77 / 100, "מעתיק את התוכנה…"); });
    progress(88, "מפעיל…");
    string vbs = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), "VODOS-M36.vbs");
    WriteLauncher(vbs, Path.Combine(Dest, "node.exe"), Path.Combine(Dest, "sync.mjs"));
    File.WriteAllText(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "VODOS.url"),
      "[InternetShortcut]\r\nURL=" + Url + "\r\n", Encoding.ASCII);
    Launch(vbs);
    if (!WaitForServer(30)) throw new Exception("התוכנה הותקנה אבל לא עלתה. נסו להפעיל מחדש את המחשב.");
    progress(100, "");
  }

  // הגרסה שכבר רצה ברקע (גם אם הותקנה עם install.cmd): התוכנה עצמה, והחלק שמעתיק לנגן
  public static void StopRunning() {
    Regex ours = new Regex(@"VODOS[^\\]*\\app\\(sync\.mjs|mtp\.ps1)", RegexOptions.IgnoreCase);
    using (ManagementObjectSearcher q = new ManagementObjectSearcher("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='node.exe' OR Name='powershell.exe'"))
      foreach (ManagementObject p in q.Get()) {
        string cmd = p["CommandLine"] as string;
        if (cmd == null || !ours.IsMatch(cmd)) continue;
        try { using (Process x = Process.GetProcessById(Convert.ToInt32(p["ProcessId"]))) { x.Kill(); x.WaitForExit(5000); } } catch (Exception) { }
      }
  }

  public static void Extract(string dir, Action<int> progress) {
    Directory.CreateDirectory(dir);
    using (ZipArchive zip = new ZipArchive(Resource("payload.zip"), ZipArchiveMode.Read)) {
      long total = 0, done = 0;
      foreach (ZipArchiveEntry e in zip.Entries) total += e.Length;
      byte[] buf = new byte[1 << 18];
      foreach (ZipArchiveEntry e in zip.Entries) {
        string path = Path.Combine(dir, e.Name), tmp = path + ".new";
        using (Stream i = e.Open()) using (FileStream o = File.Create(tmp)) {
          int n;
          while ((n = i.Read(buf, 0, buf.Length)) > 0) {
            o.Write(buf, 0, n); done += n;
            if (progress != null) progress((int)(done * 100 / total));
          }
        }
        Replace(tmp, path);
      }
    }
  }

  // הקובץ הישן יכול להיות נעול עוד רגע אחרי שהתוכנה נסגרה
  private static void Replace(string tmp, string path) {
    for (int i = 0; ; i++) {
      try { if (File.Exists(path)) File.Delete(path); File.Move(tmp, path); return; }
      catch (Exception) { if (i == 20) throw; Thread.Sleep(300); }
    }
  }

  // מפעיל את התוכנה ברקע, בלי חלון. נשמר ב-UTF-16 — כך הוא קורא גם נתיב עם שם משתמש בעברית
  public static void WriteLauncher(string vbs, string node, string script) {
    File.WriteAllText(vbs, "CreateObject(\"WScript.Shell\").Run \"\"\"" + node + "\"\" \"\"" + script + "\"\"\", 0, False\r\n", Encoding.Unicode);
  }

  public static void Launch(string vbs) {
    // UseShellExecute — כדי שהתוכנה לא תקבל בירושה את הפלט של מי שפתח את ההתקנה
    using (Process.Start(new ProcessStartInfo("wscript.exe", "\"" + vbs + "\"") { UseShellExecute = true })) { }
  }

  private static bool WaitForServer(int seconds) {
    DateTime end = DateTime.Now.AddSeconds(seconds);
    while (DateTime.Now < end) {
      try {
        HttpWebRequest r = (HttpWebRequest)WebRequest.Create(Url + "status");
        r.Proxy = null; r.Timeout = 2000;
        using (r.GetResponse()) return true;
      } catch (Exception) { Thread.Sleep(500); }
    }
    return false;
  }
}

// ---- החלון ----
public class SetupForm : Form {
  private static readonly Color Ink = Color.FromArgb(18, 20, 28), Gray = Color.FromArgb(93, 97, 112), Accent = Color.FromArgb(254, 44, 85), Ok = Color.FromArgb(23, 163, 91);
  private readonly PrivateFontCollection fonts = new PrivateFontCollection();
  private readonly float S; // קנה המידה של המסך (125%, 150%…)
  private readonly TextBlock title, text;
  private readonly BigButton button;
  private readonly Bar bar;
  private bool done;

  public SetupForm() {
    using (Graphics g = CreateGraphics()) S = g.DpiX / 96f;
    LoadFont("Assistant-Regular.ttf"); LoadFont("Assistant-ExtraBold.ttf");
    Text = "התקנת VODOS לנגן";
    AutoScaleMode = AutoScaleMode.None;
    FormBorderStyle = FormBorderStyle.FixedSingle; MaximizeBox = false; StartPosition = FormStartPosition.CenterScreen;
    RightToLeft = RightToLeft.Yes; RightToLeftLayout = true;
    BackColor = Color.White; ClientSize = new Size(P(440), P(430));
    try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch (Exception) { }

    PictureBox logo = new PictureBox { SizeMode = PictureBoxSizeMode.Zoom, Bounds = new Rectangle(P(160), P(22), P(120), P(120)) };
    logo.Image = Image.FromStream(Installer.Resource("logo.gif"));
    Controls.Add(logo);
    title = new TextBlock { Font = F(true, 30), ForeColor = Ink, Bounds = new Rectangle(P(20), P(150), P(400), P(46)) };
    text = new TextBlock { Font = F(false, 17), ForeColor = Gray, Bounds = new Rectangle(P(36), P(200), P(368), P(96)) };
    bar = new Bar { Bounds = new Rectangle(P(40), P(318), P(360), P(10)), Visible = false };
    button = new BigButton { Font = F(true, 20), BackColor = Accent, ForeColor = Color.White, Bounds = new Rectangle(P(40), P(340), P(360), P(58)), Radius = P(14) };
    button.Click += delegate { if (done) { Open(); Close(); } else Start(); };
    Controls.Add(title); Controls.Add(text); Controls.Add(bar); Controls.Add(button);
    AcceptButton = button;
    Version v = Assembly.GetExecutingAssembly().GetName().Version;
    bool update = Installer.Installed;
    Show("VODOS לנגן " + v.Major + "." + v.Minor, update
      ? "התוכנה כבר מותקנת במחשב. לחיצה אחת תעדכן אותה לגרסה הזו."
      : "התוכנה שמעבירה סרטונים מהמחשב לנגן.\nאחרי ההתקנה היא פועלת ברקע, ונפתחת לבד כשמחברים את הנגן.", update ? "עדכון" : "התקנה", Ink);
  }

  private int P(int px) { return (int)Math.Round(px * S); }

  private void LoadFont(string name) {
    using (Stream s = Installer.Resource(name)) {
      byte[] b = new byte[s.Length]; s.Read(b, 0, b.Length);
      IntPtr p = Marshal.AllocCoTaskMem(b.Length); Marshal.Copy(b, 0, p, b.Length);
      fonts.AddMemoryFont(p, b.Length); // הזיכרון נשאר עד סוף התוכנה — הגופן קורא ממנו
    }
  }
  private Font F(bool bold, float px) {
    foreach (FontFamily f in fonts.Families)
      if (f.Name.Contains("ExtraBold") == bold)
        return new Font(f, px * S, f.IsStyleAvailable(FontStyle.Regular) ? FontStyle.Regular : FontStyle.Bold, GraphicsUnit.Pixel);
    return new Font("Segoe UI", px * S, bold ? FontStyle.Bold : FontStyle.Regular, GraphicsUnit.Pixel);
  }

  private void Show(string t, string body, string btn, Color color) {
    title.ForeColor = color; title.Text = t; text.Text = body; button.Text = btn;
    title.Invalidate(); text.Invalidate(); button.Invalidate();
  }

  private void Start() {
    button.Enabled = false; bar.Value = 0; bar.Visible = true;
    Show("מתקין…", "", "רגע אחד…", Ink);
    Thread th = new Thread(delegate() {
      try {
        Installer.Install(delegate(int p, string s) { Ui(delegate { bar.Value = p; bar.Invalidate(); if (text.Text != s) { text.Text = s; text.Invalidate(); } }); });
        Ui(delegate {
          done = true; bar.Visible = false; button.Enabled = true;
          Show("מוכן!", "חברו את הנגן למחשב בכבל USB, והחלון של VODOS ייפתח לבד.\nאפשר לפתוח אותו גם מהקיצור VODOS בשולחן העבודה.", "פתיחת VODOS", Ok);
        });
      } catch (Exception e) {
        string m = e.Message;
        Ui(delegate { bar.Visible = false; button.Enabled = true; Show("ההתקנה לא הצליחה", m, "לנסות שוב", Accent); });
      }
    });
    th.IsBackground = true; th.Start();
  }
  private void Ui(MethodInvoker a) { if (!IsDisposed && IsHandleCreated) BeginInvoke(a); }
  private static void Open() { try { Process.Start(Installer.Url); } catch (Exception) { } }

  protected override void OnFormClosing(FormClosingEventArgs e) {
    if (!button.Enabled && e.CloseReason == CloseReason.UserClosing) e.Cancel = true; // באמצע ההתקנה
    base.OnFormClosing(e);
  }
}

public class TextBlock : Control {
  public TextBlock() { SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true); TabStop = false; }
  protected override void OnPaint(PaintEventArgs e) { Draw.Text(e.Graphics, Text, Font, ForeColor, ClientRectangle, StringAlignment.Near); }
}

public class Bar : Control {
  public int Value;
  public Bar() { SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true); TabStop = false; }
  protected override void OnPaint(PaintEventArgs e) {
    e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
    Rectangle r = new Rectangle(0, 0, Width - 1, Height - 1);
    using (GraphicsPath p = Draw.Round(r, Height / 2)) using (Brush b = new SolidBrush(Color.FromArgb(231, 232, 238))) e.Graphics.FillPath(b, p);
    int w = Math.Max(Height, r.Width * Value / 100);
    if (Value <= 0) return;
    Rectangle f = new Rectangle(r.Right - w, 0, w, r.Height); // מתמלא מימין
    using (GraphicsPath p = Draw.Round(f, Height / 2))
    using (Brush b = new LinearGradientBrush(new Rectangle(f.X - 1, 0, f.Width + 2, Height), Color.FromArgb(37, 244, 238), Color.FromArgb(254, 44, 85), 0f)) e.Graphics.FillPath(b, p);
  }
}

public class BigButton : Control, IButtonControl {
  public int Radius = 14;
  private bool hover;
  public BigButton() { SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.Selectable, true); Cursor = Cursors.Hand; }
  public DialogResult DialogResult { get; set; }
  public void NotifyDefault(bool value) { }
  public void PerformClick() { if (Enabled) OnClick(EventArgs.Empty); }
  protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
  protected override void OnMouseLeave(EventArgs e) { hover = false; Invalidate(); base.OnMouseLeave(e); }
  protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
  protected override void OnKeyDown(KeyEventArgs e) { if (e.KeyCode == Keys.Space) PerformClick(); base.OnKeyDown(e); }
  protected override void OnPaint(PaintEventArgs e) {
    e.Graphics.Clear(Parent.BackColor);
    e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
    Color c = !Enabled ? Color.FromArgb(200, 203, 212) : hover ? ControlPaint.Dark(BackColor, 0.02f) : BackColor;
    using (GraphicsPath p = Draw.Round(new Rectangle(0, 0, Width - 1, Height - 1), Radius)) using (Brush b = new SolidBrush(c)) e.Graphics.FillPath(b, p);
    Draw.Text(e.Graphics, Text, Font, ForeColor, ClientRectangle, StringAlignment.Center);
  }
}

public static class Draw {
  public static void Text(Graphics g, string s, Font font, Color color, Rectangle r, StringAlignment line) {
    g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
    using (StringFormat f = new StringFormat(StringFormatFlags.DirectionRightToLeft) { Alignment = StringAlignment.Center, LineAlignment = line })
    using (Brush b = new SolidBrush(color)) g.DrawString(s, font, b, r, f);
  }
  public static GraphicsPath Round(Rectangle r, int radius) {
    GraphicsPath p = new GraphicsPath(); int d = Math.Max(2, Math.Min(radius * 2, Math.Min(r.Width, r.Height)));
    p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
    p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
    p.CloseFigure(); return p;
  }
}
