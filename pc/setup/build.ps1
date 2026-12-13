# בונה את VODOS-Setup.exe עם המהדר שמגיע עם Windows. מספר הגרסה נלקח מהאפליקציה (app\AndroidManifest.xml).
# שימוש:  powershell -ExecutionPolicy Bypass -File pc\setup\build.ps1      → VODOS-Setup.exe בתיקייה הראשית
# צריך במחשב שבונה: Node.js (נכנס לתוך הקובץ) והגופן Assistant.
param([string]$Node = "$env:ProgramFiles\nodejs\node.exe")
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot; $pc = Split-Path $here; $root = Split-Path $pc
$out = Join-Path $env:LOCALAPPDATA 'VODOS-build\out-setup'
if (Test-Path $out) { Remove-Item -Recurse -Force $out }
New-Item -ItemType Directory -Force $out | Out-Null
$ver = [regex]::Match([IO.File]::ReadAllText("$root\app\AndroidManifest.xml"), 'versionName="([\d.]+)"').Groups[1].Value

# Node מוכנס רק אם הוא חתום ותקין
$sig = Get-AuthenticodeSignature $Node
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'OpenJS Foundation') { throw "node.exe לא חתום כראוי: $($sig.Status)" }

# מה שמותקן אצל המשתמש
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem, System.Drawing
$zip = [IO.Compression.ZipFile]::Open("$out\payload.zip", 'Create')
foreach ($f in "$pc\sync.mjs", "$pc\mtp.ps1", "$pc\status.html", "$pc\logo.gif", "$here\node-license.txt", $Node) {
  [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f, (Split-Path $f -Leaf), 'Optimal')
}
$zip.Dispose()

# האייקון, מתוך האייקון של האפליקציה
$src = [Drawing.Image]::FromFile("$root\app\icon.png"); $pngs = @()
foreach ($s in 16, 24, 32, 48, 64, 128, 256) {
  $b = New-Object Drawing.Bitmap $s, $s; $g = [Drawing.Graphics]::FromImage($b); $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
  $g.DrawImage($src, 0, 0, $s, $s); $g.Dispose(); $m = New-Object IO.MemoryStream; $b.Save($m, [Drawing.Imaging.ImageFormat]::Png); $b.Dispose()
  $pngs += , @($s, $m.ToArray())
}
$src.Dispose()
$w = New-Object IO.BinaryWriter ([IO.File]::Create("$out\app.ico"))
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$pngs.Count); $off = 6 + 16 * $pngs.Count
foreach ($p in $pngs) { $d = [byte]($p[0] % 256); $w.Write($d); $w.Write($d); $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$p[1].Length); $w.Write([uint32]$off); $off += $p[1].Length }
foreach ($p in $pngs) { $w.Write([byte[]]$p[1]) }
$w.Close()

[IO.File]::WriteAllText("$out\Version.cs", "using System.Reflection;`n[assembly: AssemblyTitle(`"VODOS Setup`")]`n[assembly: AssemblyProduct(`"VODOS`")]`n[assembly: AssemblyCompany(`"xnet2`")]`n[assembly: AssemblyVersion(`"$ver.0.0`")]`n[assembly: AssemblyFileVersion(`"$ver.0.0`")]`n")
$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"; $fonts = "$env:WINDIR\Fonts"; $exe = "$root\VODOS-Setup.exe"
& $csc /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 /utf8output "/out:$exe" "/win32icon:$out\app.ico" "/win32manifest:$here\app.manifest" `
  /r:System.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll /r:System.Management.dll /r:System.IO.Compression.dll `
  "/resource:$out\payload.zip,payload.zip" "/resource:$pc\logo.gif,logo.gif" "/resource:$fonts\Assistant-Regular.ttf,Assistant-Regular.ttf" "/resource:$fonts\Assistant-ExtraBold.ttf,Assistant-ExtraBold.ttf" `
  "$here\Setup.cs" "$out\Version.cs"
if ($LASTEXITCODE) { throw 'הקומפילציה נכשלה' }
"built $exe ($ver, $([math]::Round((Get-Item $exe).Length / 1MB, 1))MB)"
