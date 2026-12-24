param([string]$App, [string]$Side, [string]$Out)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W {
  delegate bool E(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(E e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", EntryPoint="GetClassLongPtrW")] public static extern IntPtr ClassLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern IntPtr SendMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, UIntPtr x);
  public static List<string> List(int pid) { var r = new List<string>(); EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) { var c = new StringBuilder(200); var t = new StringBuilder(200); GetClassNameW(h, c, 200); GetWindowTextW(h, t, 200); r.Add(h.ToInt64() + "|" + c + "|" + t); } return true; }, IntPtr.Zero); return r; }
}
"@
[void][W]::SetProcessDPIAware()
function Shot([string]$name) { $b = [System.Windows.Forms.SystemInformation]::VirtualScreen; $i = New-Object System.Drawing.Bitmap $b.Width, $b.Height; $g = [System.Drawing.Graphics]::FromImage($i); $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); $i.Save("$Out\$Side-$name.png"); $g.Dispose(); $i.Dispose(); "SHOT $Side-$name" }
$data = "$env:RUNNER_TEMP\data-$Side"; New-Item -ItemType Directory $data | Out-Null
$seed = @{version=2;profiles=@{default=@{id='default';name='Personal';color='#007AFF';icon=$null;createdAt=1}};profileOrder=@('default');windows=@(@{id='w1';profileId='default';incognito=$false;sidebarOpen=$true;frame=@(40,40,900,560);createdAt=1;tabIds=@();activeTabIds=@{}});windowOrder=@('w1');focusedWindowId='w1';tabs=@();groups=@();splits=@();closedTabs=@();closedWindows=@();closedGroups=@();cleanedTabs=@();settings=@{defaultProfileId='default';onboardingCompleted=$true;cliControl=$true;restoreSession=$true;warnBeforeQuitting=$false}}
$utf8 = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllText("$data\session.json", ($seed | ConvertTo-Json -Depth 10), $utf8)
[IO.File]::WriteAllText("$data\telemetry.json", '{"version":2,"sharing":false,"installId":"99999999-2222-4333-8444-555555555555","decidedAt":1,"askDoneAt":1,"epoch":"q","crashCursor":1}', $utf8)
$env:ARDIA_DATA_DIR = $data
$note = Start-Process notepad.exe -PassThru
$p = Start-Process "$App\Ardia.exe" -ArgumentList '--no-onboarding' -WorkingDirectory $App -PassThru
$rows = @(); foreach ($n in 1..60) { Start-Sleep 1; $rows = [W]::List($p.Id); if ($rows.Count) { break } }
Start-Sleep 8; $rows = [W]::List($p.Id)
foreach ($row in $rows) {
  $h, $class, $title = $row -split '\|', 3; $h = [IntPtr][int64]$h
  $r = [ordered]@{side=$Side;class=$class;title=$title;classBig=[W]::ClassLong($h,-14).ToInt64();classSmall=[W]::ClassLong($h,-34).ToInt64();getBig=[W]::SendMessageW($h,0x7F,[IntPtr]1,[IntPtr]::Zero).ToInt64();getSmall=[W]::SendMessageW($h,0x7F,[IntPtr]0,[IntPtr]::Zero).ToInt64()}
  foreach ($k in 'classBig','classSmall') { if ($r[$k]) { $icon = [System.Drawing.Icon]::FromHandle([IntPtr]$r[$k]); $r["$k`Size"] = "$($icon.Width)x$($icon.Height)"; $icon.ToBitmap().Save("$Out\$Side-$k.png") } }
  "ICON $($r | ConvertTo-Json -Compress)"
}
Shot window
[W]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 200; [W]::keybd_event(9, 0, 0, [UIntPtr]::Zero); [W]::keybd_event(9, 0, 2, [UIntPtr]::Zero); Start-Sleep 2
Shot alt-tab
[W]::keybd_event(0x1B, 0, 0, [UIntPtr]::Zero); [W]::keybd_event(0x1B, 0, 2, [UIntPtr]::Zero); [W]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
Stop-Process -Id $p.Id -Force; Stop-Process -Id $note.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 3
