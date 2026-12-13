# עבודה מול הנגן דרך MTP (הוא מתחבר כמכשיר נייד, בלי אות כונן), בעזרת Shell.Application של Windows.
#   mtp.ps1 find                                → האם מחובר נגן עם אפליקציית VODOS, וכמה מקום פנוי בו
#   mtp.ps1 state  -Local <תיקייה>              → אילו קבצים כבר בנגן, ומה כתוב ב-state האחרון של האפליקציה
#   mtp.ps1 put    -Local <תיקייה> -List <שם>    → מעתיק לנגן קובץ אחד (הודעת מצב)
#   mtp.ps1 push   -Local <תיקייה> -List <קובץ>  → מעתיק לנגן את הקבצים שברשימה ועוד לא נמצאים בו
#   mtp.ps1 serve                               → נשאר פתוח ומקבל פקודות (שורת JSON לכל פקודה) — הפעלה של
#                                                 PowerShell לוקחת כמה שניות, אז התוכנה לא מפעילה אותו מחדש בכל פעם
param(
  [Parameter(Position = 0)][string]$Action,
  [string]$Device = '',
  [string]$Local,
  [string]$List,
  [string]$Target = 'Android\data\il.vodos.offline\files',
  [string]$Storage = '',  # האחסון שעבד בפעם הקודמת (למשל כרטיס הזיכרון) — מועדף
  [string]$Session = '',  # מזהה החיבור הנוכחי — בקשת עצירה מהאפליקציה היא הקובץ stop-<מזהה>.txt
  [string]$Clean = '',    # עדכון יומי: האפליקציה מוחקת מהנגן כל סרטון שלא ברשימה, לפני ההעתקה
  [string]$Wait = ''      # הקבצים עוד יורדים: מחכים לכל אחד (או ל-<שם>.skip אם ההורדה נכשלה), ומוחקים אותו מהמחשב אחרי ההעתקה
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
[Console]::InputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

function Out-Json($o) { [Console]::Out.WriteLine(($o | ConvertTo-Json -Compress -Depth 4)); [Console]::Out.Flush() }

function Get-Child($folder, $name) {
  try { $i = $folder.ParseName($name); if ($i) { return $i } } catch {}  # ישירות לפי שם — הרבה יותר מהיר מלעבור על כל התיקייה
  foreach ($i in $folder.Items()) { if ($i.Name -eq $name) { return $i } }
  return $null
}

function Get-Path($folder, $path) {
  foreach ($part in $path.Split('\')) {
    $child = Get-Child $folder $part
    if (-not $child) { return $null }
    $folder = $child.GetFolder
  }
  return $folder
}

# -Device <שם> מגביל למכשיר מסוים.
# כל האחסונים שיש בהם את התיקייה של האפליקציה, מהמועדף: זה שעבד בפעם הקודמת (-Storage), אחר כך זה שכבר יש בו
# סרטונים, ואחר כך הכי הרבה מקום. (בזיכרון הפנימי של אנדרואיד 11+ אסור למחשב לכתוב לתיקייה של אפליקציה,
# ומיד אחרי החיבור הרשימה בכרטיס לפעמים עוד לא נטענה — לכן לא סומכים רק על "יש בו סרטונים".)
function Storage-Names {
  $names = @()
  foreach ($dev in (New-Object -ComObject Shell.Application).Namespace(17).Items()) {
    if ($dev.IsFileSystem -or ($Device -and $dev.Name -ne $Device)) { continue }
    $names += @($dev.GetFolder.Items() | Where-Object { $_.IsFolder } | ForEach-Object { $_.Name })
  }
  return $names
}

# הזיכרון הפנימי של המכשיר (להבדיל מכרטיס זיכרון), לפי השם שאנדרואיד נותן לו
function Test-Internal($name) { return $name -match 'פנימי|internal' }

# מיד אחרי החיבור אנדרואיד מציג קודם את הזיכרון הפנימי ורק אחר כך את הכרטיס. מחכים שהאחסון שעבד בפעם
# הקודמת יופיע, ושרשימת האחסונים תפסיק להשתנות — אחרת בוחרים בטעות בזיכרון הפנימי.
# השם של הכרטיס יכול להשתנות (למשל מ-UsbStorage ל-android): אם הרשימה יציבה 12 שניות, השם השמור לא בה, ויש בה
# כרטיס אחר — מוותרים על השם השמור ובוחרים מחדש. אם יש רק זיכרון פנימי — ממשיכים לחכות לכרטיס (עד 35 שניות)
function Wait-Storages {
  if ($script:WaitFailed) { return }  # כבר חיכינו בפקודה הזו, והאחסון לא הופיע
  $end = (Get-Date).AddSeconds($(if ($Storage) { 35 } else { 20 })); $prev = $null; $since = Get-Date
  while ((Get-Date) -lt $end) {
    $names = @(Storage-Names); $now = $names -join '|'
    if ($now -ne $prev) { $since = Get-Date }
    elseif ($now) {
      if (-not $Storage -or $names -contains $Storage) { return }
      if (((Get-Date) - $since).TotalSeconds -ge 12 -and @($names | Where-Object { -not (Test-Internal $_) }).Count) { $script:Storage = ''; return }
    }
    $prev = $now
    Start-Sleep -Milliseconds 1500
  }
  if ($Storage) { $script:WaitFailed = $true }
}

# האם המכשיר עדיין מחובר — בודקים לפני כל העתקה, כי העתקה למכשיר שנותק מקפיצה חלון שגיאה של Windows
function Test-Connected { return [bool](@(Storage-Names).Count) }

# בנגן עם אנדרואיד 11+ בלי כרטיס זיכרון Windows לא מצליח לכתוב ל-Android\data — שם האפליקציה יוצרת תיקייה גלויה
# VODOS (עם vodos.txt) בשורש הזיכרון, וכל הקבצים עוברים דרכה. אחרת — התיקייה הרגילה של האפליקציה
function Resolve-Target($sf) {
  $pub = Get-Child $sf 'VODOS'
  if ($pub -and $pub.IsFolder -and (Get-Child $pub.GetFolder 'vodos.txt')) { return 'VODOS' }
  return $Target
}

function Get-Storages {
  Wait-Storages
  $sh = New-Object -ComObject Shell.Application
  $list = @()
  foreach ($dev in $sh.Namespace(17).Items()) {
    if ($dev.IsFileSystem -or ($Device -and $dev.Name -ne $Device)) { continue }  # כוננים רגילים (C: וכו') לא מעניינים
    foreach ($s in @($dev.GetFolder.Items())) {
      if (-not $s.IsFolder) { continue }
      $t = Resolve-Target $s.GetFolder
      # התיקייה של האפליקציה (files עוד יכולה לא להיות) — או התיקייה הגלויה עצמה
      $app = if ($t -eq $Target) { Get-Path $s.GetFolder $Target.Substring(0, $Target.LastIndexOf('\')) } else { Get-Path $s.GetFolder $t }
      if (-not $app) { continue }
      $score = [double]$s.ExtendedProperty('System.FreeSpace')
      $files = if ($t -eq $Target) { $c = Get-Child $app 'files'; if ($c) { $c.GetFolder } } else { $app }
      $hasIndex = [bool]($files -and (@($files.Items()) | Where-Object { $_.Name -like 'index-*.json' }))
      if ($hasIndex) { $score += 2e15 }                          # הסרטונים כבר שם — הכי חשוב
      if ($Storage -and $s.Name -eq $Storage) { $score += 1e15 }
      if (Test-Internal $s.Name) { $score -= 1e14 }              # כרטיס זיכרון עדיף על הזיכרון הפנימי, גם אם פנוי בו פחות
      $list += [pscustomobject]@{ Item = $s; Score = $score; HasIndex = $hasIndex }
    }
  }
  $sorted = @($list | Sort-Object Score -Descending)
  # כבר ידוע איפה הסרטונים (-Storage): רק שם, אף פעם לא אחסון אחר. אם הוא לא זמין — אין לאן להעתיק
  if ($Storage) { $sorted = @($sorted | Where-Object { $_.Item.Name -eq $Storage }) }
  $script:FirstHasIndex = [bool]($sorted.Count -and $sorted[0].HasIndex)
  return @($sorted | ForEach-Object { $_.Item })
}
function Get-Storage { return (Get-Storages | Select-Object -First 1) }

# התיקייה של האפליקציה באחסון המועדף — ישירות, בלי סריקה של כל האחסונים
function Get-AppFolder {
  if ($Storage) {
    foreach ($dev in (New-Object -ComObject Shell.Application).Namespace(17).Items()) {
      if ($dev.IsFileSystem) { continue }
      $s = Get-Child $dev.GetFolder $Storage
      if ($s) { $f = Get-Path $s.GetFolder (Resolve-Target $s.GetFolder); if ($f) { return $f } }
    }
  }
  $s = Get-Storage
  if ($s) { return (Get-Path $s.GetFolder (Resolve-Target $s.GetFolder)) }
  return $null
}

# האם ביקשו בנגן לעצור את החיבור הזה: הקובץ stop-<מזהה החיבור>.txt (חיפוש ישיר לפי שם, בתיקייה טרייה)
function Test-Stop {
  if (-not $Session) { return $false }
  if (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA "VODOS-M36\stop-$Session.flag")) { return $true }  # עצירה מהחלון במחשב
  $folder = Get-AppFolder
  if (-not $folder) { return $false }
  $n = "stop-$Session.txt"
  $i = $folder.ParseName($n)
  return [bool]($i -and $i.Name -eq $n)
}

function Invoke-Action {
switch ($Action) {
  # בדיקה מהירה (שנייה): האם מחובר מכשיר נייד עם אחסון. החיפוש של תיקיית האפליקציה איטי — הוא נעשה רק אחרי
  # שכבר נשלחה לנגן ההודעה "מחובר"
  'find' {
    $sh = New-Object -ComObject Shell.Application
    foreach ($dev in $sh.Namespace(17).Items()) {
      if ($dev.IsFileSystem -or ($Device -and $dev.Name -ne $Device)) { continue }
      if (@($dev.GetFolder.Items() | Where-Object { $_.IsFolder }).Count) { Out-Json @{ connected = $true; device = $dev.Name }; return }
    }
    Out-Json @{ connected = $false }
  }

  # מה כבר יש בנגן, וקובץ ה-state האחרון של האפליקציה (אהבתי / נצפו / הגדרות) — מועתק ל-<Local> ונקרא משם
  'state' {
    $s = Get-Storage
    if (-not $s) { Out-Json @{ error = $(if (Test-Connected) { 'no storage' } else { 'not connected' }) }; return }
    $folder = Get-Path $s.GetFolder (Resolve-Target $s.GetFolder)
    if (-not $folder) { Out-Json @{ have = @(); state = $null }; break }
    $items = @($folder.Items())
    $have = @($items | ForEach-Object { [string]$_.Name })
    # הגודל של כל סרטון שכבר בנגן — נספר בנפח המירבי (המחשב לא שומר עותק)
    $sizes = @{}
    foreach ($i in $items) { if ($i.Name -match '\.(mp4|mov|m4v|webm)$') { $sizes[[string]$i.Name] = [double]$i.ExtendedProperty('System.Size') } }
    $text = $null
    $states = @($items | Where-Object { $_.Name -match '^state-\d+\.json$' } | Sort-Object { [long]($_.Name -replace '\D', '') } -Descending)
    foreach ($st in $states) {
      $dest = Join-Path $Local $st.Name
      Remove-Item -LiteralPath $dest -ErrorAction SilentlyContinue
      (New-Object -ComObject Shell.Application).Namespace($Local).CopyHere($st, 4 + 16 + 1024)
      $deadline = (Get-Date).AddSeconds(20)
      while ((Get-Date) -lt $deadline -and -not (Test-Path -LiteralPath $dest)) { Start-Sleep -Milliseconds 300 }
      Start-Sleep -Milliseconds 300
      try { $text = [IO.File]::ReadAllText($dest, [Text.Encoding]::UTF8); Remove-Item -LiteralPath $dest } catch { $text = $null }
      if ($text) { break }
    }
    Out-Json @{ have = $have; sizes = $sizes; state = $text; storage = $s.Name; hasIndex = $script:FirstHasIndex; free = [double]$s.ExtendedProperty('System.FreeSpace') }
  }

  # האם ביקשו בנגן לעצור את העדכון
  'stopcheck' {
    Out-Json @{ stop = (Test-Stop) }
  }

  # קובץ אחד מהנגן למחשב (למשל applog.txt — היומן של האפליקציה), מודפס כטקסט
  'pull' {
    $s = Get-Storage
    if (-not $s) { Out-Json @{ error = 'not connected' }; return }
    $folder = Get-Path $s.GetFolder (Resolve-Target $s.GetFolder)
    $item = if ($folder) { $folder.ParseName($List) } else { $null }
    if (-not $item) { Out-Json @{ error = 'not found' }; return }
    $dest = Join-Path $Local $List
    Remove-Item -LiteralPath $dest -ErrorAction SilentlyContinue
    (New-Object -ComObject Shell.Application).Namespace($Local).CopyHere($item, 4 + 16 + 1024)
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline -and -not (Test-Path -LiteralPath $dest)) { Start-Sleep -Milliseconds 300 }
    Start-Sleep -Milliseconds 300
    Out-Json @{ text = [IO.File]::ReadAllText($dest, [Text.Encoding]::UTF8) }
  }

  # קובץ אחד לנגן (הודעת מצב status-*.json) — בלי רשימת התקדמות
  # למקום שבו הסרטונים (או, בפעם הראשונה, לאחסון הכי מתאים). בודק שהקובץ באמת הגיע
  'put' {
    if ($Storage) { Wait-Storages; $folder = Get-AppFolder } else { $s = Get-Storage; $folder = if ($s) { Get-Path $s.GetFolder (Resolve-Target $s.GetFolder) } else { $null } }
    if (-not $folder) { Out-Json @{ error = 'not connected' }; return }
    if (-not (Test-Connected)) { Out-Json @{ error = 'disconnected' }; return }
    $folder.CopyHere((Join-Path $Local $List), 4 + 16 + 1024)
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline -and -not $folder.ParseName($List)) { Start-Sleep -Milliseconds 300 }
    Out-Json @{ ok = [bool]$folder.ParseName($List) }
  }

  'push' {
    $s = Get-Storage
    if (-not $s) { Out-Json @{ error = 'not connected' }; return }
    $folder = $s.GetFolder
    foreach ($part in (Resolve-Target $s.GetFolder).Split('\')) {  # תיקיית האפליקציה כבר קיימת; כאן נוצרת רק files אם חסרה
      $child = Get-Child $folder $part
      if (-not $child) { $folder.NewFolder($part); Start-Sleep -Milliseconds 700; $child = Get-Child $folder $part }
      if (-not $child) { Out-Json @{ error = "cannot create $part" }; return }
      $folder = $child.GetFolder
    }
    $have = @{}
    foreach ($i in $folder.Items()) { $have[$i.Name] = $true }
    # [string] — בלי זה כל שורה נושאת מאפיינים של PowerShell, וה-JSON מתנפח למגה-בייטים
    $all = @(Get-Content -LiteralPath $List -Encoding UTF8 | ForEach-Object { [string]$_ } | Where-Object { $_ })
    $names = $all | Where-Object { -not $have.ContainsKey($_) }
    if ($Wait) { $names = @($names) } else { $names = @($names | Where-Object { Test-Path -LiteralPath (Join-Path $Local $_) }) }
    Out-Json @{ todo = $names.Count; existing = $have.Count }

    function Copy-One($n) {
      if (-not (Test-Connected)) { return $false }
      $path = Join-Path $Local $n
      $size = (Get-Item -LiteralPath $path).Length
      $folder.CopyHere($path, 4 + 16 + 1024)  # בלי חלון התקדמות, "כן לכל", בלי חלונות שגיאה
      # ההעתקה רצה ברקע — מחכים שהקובץ יופיע בנגן (אחרת סגירת התהליך עוצרת אותה)
      $deadline = (Get-Date).AddSeconds(30 + $size / 1MB * 3); $nextStop = (Get-Date).AddSeconds(2)
      while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 400
        $it = $folder.ParseName($n)
        if (-not $it) { $it = Get-Child $folder $n }
        if ($it -and [double]$it.ExtendedProperty('System.Size') -ge $size) { return $true }
        # גם באמצע קובץ גדול — כל 2 שניות בודקים אם ביקשו לעצור, כדי לא להתחיל את הבא
        if ((Get-Date) -gt $nextStop) { $nextStop = (Get-Date).AddSeconds(2); if (-not (Test-Connected)) { return $false }; if (Test-Stop) { $script:StopHit = $true; return $false } }
      }
      return $false
    }

    # קודם רשימת הקבצים שעומדים להגיע (sync-*.json) — ממנה האפליקציה בנגן מציגה את ההתקדמות
    # בעדכון יומי — גם כשאין מה להעתיק: הרשימה המלאה (keep) אומרת לאפליקציה מה למחוק
    if ($names.Count -or $Clean) {
      $sync = 'sync-' + [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + '.json'
      $o = @{ total = $names.Count; files = @($names); session = $Session }
      if ($Clean) { $o.clean = $true; $o.keep = $all }
      $json = $o | ConvertTo-Json -Compress
      [IO.File]::WriteAllText((Join-Path $Local $sync), $json, (New-Object Text.UTF8Encoding $false))
      $okSync = Copy-One $sync
      Remove-Item -LiteralPath (Join-Path $Local $sync) -ErrorAction SilentlyContinue
      # אפילו הקובץ הקטן הזה לא הגיע — Windows לא מצליח לכתוב לנגן; עדיף להגיד מיד מאשר להיתקע על הסרטונים
      if (-not $okSync -and -not $script:StopHit) { Out-Json @{ error = $(if (Test-Connected) { 'cannot write' } else { 'disconnected' }); copied = 0 }; return }
      if ($Clean) { Start-Sleep -Seconds 5 }  # זמן לאפליקציה למחוק את הישנים ולפנות מקום
    }
    $done = 0; $script:StopHit = $false
    foreach ($n in $names) {
      if (-not (Test-Connected)) { Out-Json @{ error = 'disconnected'; copied = $done }; return }
      # לפני כל קובץ: אם ביקשו בנגן לעצור — מפסיקים (מה שכבר הועתק נשאר)
      if ($script:StopHit -or (Test-Stop)) { Out-Json @{ stopped = $true; copied = $done }; return }
      $path = Join-Path $Local $n
      if ($Wait) {
        # הקובץ עוד יורד — מחכים לו (וכל 3 שניות בודקים שהנגן מחובר ושלא ביקשו לעצור)
        $next = (Get-Date).AddSeconds(3)
        while (-not (Test-Path -LiteralPath $path) -and -not (Test-Path -LiteralPath "$path.skip")) {
          Start-Sleep -Milliseconds 300
          if ((Get-Date) -gt $next) {
            $next = (Get-Date).AddSeconds(3)
            if (-not (Test-Connected)) { Out-Json @{ error = 'disconnected'; copied = $done }; return }
            if (Test-Stop) { Out-Json @{ stopped = $true; copied = $done }; return }
          }
        }
        if (-not (Test-Path -LiteralPath $path)) { $done++; Out-Json @{ file = $n; ok = $false; skipped = $true; done = $done }; continue }
      }
      $ok = Copy-One $n
      # נותק באמצע — הקובץ נשאר במחשב, כדי לא להוריד אותו שוב כשהנגן חוזר
      if (-not $ok -and -not $script:StopHit -and -not (Test-Connected)) { Out-Json @{ error = 'disconnected'; copied = $done }; return }
      if ($Wait) { Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue }
      $done++
      Out-Json @{ file = $n; ok = $ok; done = $done }
    }
    Out-Json @{ finished = $true; copied = $done }
  }


  default { Out-Json @{ error = "unknown action: $Action" } }
}
}

if ($Action -eq 'serve') {
  # כל שורה: {"id":1,"action":"put","local":"…","list":"…","storage":"…","session":"…"}; בסוף כל פקודה: {"end":1}
  while ($null -ne ($line = [Console]::In.ReadLine())) {
    if (-not $line.Trim()) { continue }
    $req = $line | ConvertFrom-Json
    $Action = [string]$req.action; $Local = [string]$req.local; $List = [string]$req.list
    $Storage = [string]$req.storage; $Session = [string]$req.session; $Clean = [string]$req.clean; $Wait = [string]$req.wait; $script:WaitFailed = $false
    try { Invoke-Action } catch { Out-Json @{ error = $_.Exception.Message } }
    Out-Json @{ end = $req.id }
  }
} else {
  Invoke-Action
}
