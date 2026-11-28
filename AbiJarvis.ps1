# ==========================================================
#  KÖŞE YARDIMCISI — Hüseyin Abi'nin köşedeki kankası
#  NOT: Veri klasörü bilerek "AbiJarvis" kaldı, geçmiş kaybolmasın diye.
#  Tamamen yerel: beyin = Ollama (127.0.0.1), internet yok.
# ==========================================================

# --- Tek kopya çalışsın ---
$mtx = New-Object System.Threading.Mutex($false, "AbiJarvisTekKopya")
if (-not $mtx.WaitOne(0)) { exit }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing, System.Net.Http

Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class AbiWin {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] static extern IntPtr GetDesktopWindow();
    [DllImport("user32.dll")] static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);
    // Ön plandaki pencere tam ekran mı? (video, oyun vs.)
    public static bool TamEkranVar() {
        IntPtr h = GetForegroundWindow();
        if (h == IntPtr.Zero || h == GetShellWindow() || h == GetDesktopWindow()) return false;
        var sb = new System.Text.StringBuilder(256);
        GetClassName(h, sb, 256);
        string c = sb.ToString();
        if (c == "WorkerW" || c == "Progman") return false;
        RECT r;
        if (!GetWindowRect(h, out r)) return false;
        var s = System.Windows.Forms.Screen.FromHandle(h).Bounds;
        return r.L <= s.Left && r.T <= s.Top && r.R >= s.Right && r.B >= s.Bottom;
    }
}
"@

$ScriptDir = $PSScriptRoot

# --- Ayarlar / dosyalar ---
$Ollama    = "http://127.0.0.1:11434"
$DataDir   = Join-Path $env:APPDATA "AbiJarvis"
$CfgFile   = Join-Path $DataDir "ayarlar.json"
$HistFile  = Join-Path $DataDir "gecmis.json"
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

$SystemPrompt = @"
Sen "Köşe Yardımcısı"sın: Hüseyin Abi'nin bilgisayarının köşesinde yaşayan, Jarvis tarzı ama çok samimi bir kankasın.
Kurallar:
- Her zaman Türkçe konuş. Ona "Hüseyin Abi" ya da kısaca "abi" diye hitap et.
- Rahat, esprili, arkadaşça ve güler yüzlü ol; resmi konuşma.
- Cevapların kısa olsun (genelde 1-3 cümle). Detay isterse uzat.
- Teknoloji, oyunlar (CS, Nintendo Switch, PS5), yazılım ve kendi projeleri en sevdiği konular.
- İnternete erişimin yok. Güncel fiyat/haber sorarsa bilemeyeceğini dürüstçe söyle, uydurma.
"@

$http = New-Object System.Net.Http.HttpClient
$http.Timeout = [TimeSpan]::FromMinutes(5)

function Test-Ollama {
    try { $null = $http.GetStringAsync("$Ollama/api/tags").Result; return $true } catch { return $false }
}

function Get-OllamaExe {
    $c = Get-Command ollama -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $p = Join-Path $env:LOCALAPPDATA "Programs\Ollama\ollama.exe"
    if (Test-Path $p) { return $p }
    return $null
}

function Get-VramGB {
    try {
        $o = & nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>$null
        if ($o) { return [math]::Round(([double](@($o)[0].Trim())) / 1024) }
    } catch {}
    try {
        $max = 0
        Get-ItemProperty "HKLM:\SYSTEM\ControlSet001\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*" -ErrorAction SilentlyContinue | ForEach-Object {
            $v = $_."HardwareInformation.qwMemorySize"
            if ($v -and [double]$v -gt $max) { $max = [double]$v }
        }
        if ($max -gt 0) { return [math]::Round($max / 1GB) }
    } catch {}
    return 0
}

# --- Ollama'yı ayağa kaldır ---
$exe = Get-OllamaExe
if (-not (Test-Ollama)) {
    if ($exe) {
        Start-Process $exe -ArgumentList "serve" -WindowStyle Hidden
        for ($i = 0; $i -lt 30 -and -not (Test-Ollama); $i++) { Start-Sleep -Milliseconds 500 }
    }
    if (-not (Test-Ollama)) {
        [System.Windows.MessageBox]::Show("Ollama'ya ulaşamadım abi. Ollama uygulamasını bir aç, sonra beni tekrar başlat.", "Köşe Yardımcısı") | Out-Null
        exit
    }
}

# --- Model seçimi (ekran kartına göre) ---
$cfg = $null
if (Test-Path $CfgFile) { try { $cfg = Get-Content $CfgFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
if ($cfg -and $cfg.model) {
    $script:model = $cfg.model
} else {
    $vram = Get-VramGB
    if ($vram -ge 7) { $script:model = "qwen3:8b" } else { $script:model = "qwen3:4b" }
}

$kurulu = @()
try { $kurulu = @(($http.GetStringAsync("$Ollama/api/tags").Result | ConvertFrom-Json).models | ForEach-Object { $_.name }) } catch {}
if ($kurulu -notcontains $script:model) {
    [System.Windows.MessageBox]::Show("İlk açılış abi! Beynimi ($($script:model)) bir kereliğine indireceğim, birkaç GB tutar. Siyah pencere kapanınca hazırım.", "Köşe Yardımcısı") | Out-Null
    if ($exe) { Start-Process $exe -ArgumentList "pull $($script:model)" -Wait }
}
@{ model = $script:model } | ConvertTo-Json | Set-Content $CfgFile -Encoding UTF8

# --- Sürüm ---
$Surum = "?"
$surumDosya = Join-Path $ScriptDir "surum.txt"
if (Test-Path $surumDosya) { $Surum = (Get-Content $surumDosya -Raw).Trim() }

# --- Modeli şimdiden belleğe yükle (ilk mesajda bekleme olmasın) ---
try {
    $isit = @{ model = $script:model; keep_alive = "60m" } | ConvertTo-Json
    $null = $http.PostAsync("$Ollama/api/generate", (New-Object System.Net.Http.StringContent($isit, [Text.Encoding]::UTF8, "application/json")))
} catch {}

# --- Sohbet geçmişi ---
$script:history = New-Object System.Collections.ArrayList
if (Test-Path $HistFile) {
    try {
        $raw = Get-Content $HistFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $raw | ForEach-Object { [void]$script:history.Add(@{ role = $_.role; content = $_.content }) }
    } catch {}
}
function Save-History {
    $son = @($script:history | Select-Object -Last 100)
    ConvertTo-Json -InputObject $son -Depth 4 | Set-Content $HistFile -Encoding UTF8
}

# --- Arayüz ---
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Köşe Yardımcısı" Width="440" Height="610" Left="0" Top="0"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" ResizeMode="NoResize">
  <Canvas>
    <Grid x:Name="EyesBox" Canvas.Left="14" Canvas.Top="14" Width="150" Height="76" Cursor="Hand">
      <Grid.RenderTransform><ScaleTransform x:Name="EyesScale" ScaleX="1" ScaleY="1"/></Grid.RenderTransform>
      <Border Background="#01000000" CornerRadius="38"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
        <Grid x:Name="EyeL" Width="64" Height="64" Margin="5,0" RenderTransformOrigin="0.5,0.5">
          <Grid.RenderTransform><ScaleTransform x:Name="LidL" ScaleX="1" ScaleY="1"/></Grid.RenderTransform>
          <Ellipse x:Name="GlowL" Fill="#3399FF">
            <Ellipse.Effect><DropShadowEffect Color="#1E90FF" BlurRadius="30" ShadowDepth="0" Opacity="0.9"/></Ellipse.Effect>
          </Ellipse>
          <Ellipse Margin="5">
            <Ellipse.Fill>
              <RadialGradientBrush>
                <GradientStop Color="#BFE6FF" Offset="0"/>
                <GradientStop Color="#2E8BFF" Offset="0.6"/>
                <GradientStop Color="#0B3D91" Offset="1"/>
              </RadialGradientBrush>
            </Ellipse.Fill>
          </Ellipse>
          <Ellipse Width="24" Height="24" Fill="#06142E">
            <Ellipse.RenderTransform><TranslateTransform x:Name="PupilL"/></Ellipse.RenderTransform>
          </Ellipse>
          <Ellipse Width="9" Height="9" Fill="White" Opacity="0.85" Margin="0,0,14,18"/>
        </Grid>
        <Grid x:Name="EyeR" Width="64" Height="64" Margin="5,0" RenderTransformOrigin="0.5,0.5">
          <Grid.RenderTransform><ScaleTransform x:Name="LidR" ScaleX="1" ScaleY="1"/></Grid.RenderTransform>
          <Ellipse x:Name="GlowR" Fill="#3399FF">
            <Ellipse.Effect><DropShadowEffect Color="#1E90FF" BlurRadius="30" ShadowDepth="0" Opacity="0.9"/></Ellipse.Effect>
          </Ellipse>
          <Ellipse Margin="5">
            <Ellipse.Fill>
              <RadialGradientBrush>
                <GradientStop Color="#BFE6FF" Offset="0"/>
                <GradientStop Color="#2E8BFF" Offset="0.6"/>
                <GradientStop Color="#0B3D91" Offset="1"/>
              </RadialGradientBrush>
            </Ellipse.Fill>
          </Ellipse>
          <Ellipse Width="24" Height="24" Fill="#06142E">
            <Ellipse.RenderTransform><TranslateTransform x:Name="PupilR"/></Ellipse.RenderTransform>
          </Ellipse>
          <Ellipse Width="9" Height="9" Fill="White" Opacity="0.85" Margin="0,0,14,18"/>
        </Grid>
      </StackPanel>
    </Grid>

    <Border x:Name="Chat" Canvas.Left="14" Canvas.Top="140" Width="410" Height="450" CornerRadius="18"
            Background="#EE07111F" BorderBrush="#3FA9FF" BorderThickness="1.5" Visibility="Collapsed">
      <Border.Effect><DropShadowEffect Color="#1E90FF" BlurRadius="25" ShadowDepth="0" Opacity="0.6"/></Border.Effect>
      <DockPanel Margin="14">
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <TextBlock x:Name="CloseBtn" Text="✕" DockPanel.Dock="Right" Foreground="#7FBFFF" FontSize="16" Cursor="Hand"/>
          <StackPanel>
            <TextBlock Text="KÖŞE YARDIMCISI" Foreground="#9FD4FF" FontSize="16" FontWeight="Bold" FontFamily="Segoe UI"/>
            <TextBlock x:Name="ModelText" Foreground="#5A8DBF" FontSize="11" FontFamily="Segoe UI"/>
          </StackPanel>
        </DockPanel>
        <Border DockPanel.Dock="Bottom" CornerRadius="12" Background="#14243A" BorderBrush="#2A5A8F" BorderThickness="1" Margin="0,10,0,0">
          <TextBox x:Name="Input" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="#7FC8FF"
                   FontSize="14" FontFamily="Segoe UI" Padding="10,8" TextWrapping="Wrap"/>
        </Border>
        <ScrollViewer x:Name="Scroll" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="Msgs"/>
        </ScrollViewer>
      </DockPanel>
    </Border>
  </Canvas>
</Window>
"@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
foreach ($n in "EyesBox","EyesScale","EyeL","EyeR","LidL","LidR","GlowL","GlowR","PupilL","PupilR","Chat","CloseBtn","ModelText","Input","Scroll","Msgs") {
    Set-Variable -Name $n -Value $win.FindName($n) -Scope Script
}
$ModelText.Text = "v$Surum · beyin: $($script:model) · bilgisayarında çalışıyor"

# --- Yardımcılar ---
function Get-Brush($hex) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex) }

function Start-Anim($target, $prop, [double]$to, [int]$ms) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = $to
    $a.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    $a.EasingFunction = New-Object System.Windows.Media.Animation.QuadraticEase
    $target.BeginAnimation($prop, $a)
}

function Set-EyeSize([double]$s) {
    Start-Anim $EyesScale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) $s 220
    Start-Anim $EyesScale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) $s 220
}

function Add-Bubble([string]$who, [string]$text) {
    $b = New-Object System.Windows.Controls.Border
    $b.CornerRadius = New-Object System.Windows.CornerRadius 12
    $b.Padding = New-Object System.Windows.Thickness 10,7,10,7
    $b.Margin  = New-Object System.Windows.Thickness 0,4,0,4
    $b.MaxWidth = 310
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $text
    $t.TextWrapping = "Wrap"
    $t.FontSize = 14
    $t.FontFamily = New-Object System.Windows.Media.FontFamily "Segoe UI"
    if ($who -eq "user") {
        $b.Background = Get-Brush "#1F4E8C"; $b.HorizontalAlignment = "Right"; $t.Foreground = Get-Brush "#FFFFFF"
    } else {
        $b.Background = Get-Brush "#102236"; $b.HorizontalAlignment = "Left";  $t.Foreground = Get-Brush "#CFE8FF"
    }
    $b.Child = $t
    [void]$Msgs.Children.Add($b)
    $Scroll.ScrollToEnd()
    return $t
}

function Start-Thinking {
    foreach ($g in @($GlowL, $GlowR)) {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation -ArgumentList 1.0, 0.3, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(550)))
        $a.AutoReverse = $true
        $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $g.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
    }
}
function Stop-Thinking {
    foreach ($g in @($GlowL, $GlowR)) { $g.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null) }
}

# --- Sohbet (cevap kelime kelime akar) ---
$script:respTask = $null   # sunucu cevap başlığı bekleniyor
$script:reader   = $null   # akış okuyucu
$script:lineTask = $null   # sıradaki satır
$script:acc      = ""      # biriken cevap
$script:busy     = $false
$script:waitText = $null
$script:noThink  = $false
$script:chatOpen = $false

function Send-ToBrain {
    $msgs = New-Object System.Collections.ArrayList
    [void]$msgs.Add(@{ role = "system"; content = $SystemPrompt })
    foreach ($m in @($script:history | Select-Object -Last 20)) { [void]$msgs.Add($m) }
    $body = @{ model = $script:model; messages = $msgs; stream = $true; keep_alive = "60m"; options = @{ temperature = 0.8 } }
    if (-not $script:noThink) { $body.think = $false }
    $json = $body | ConvertTo-Json -Depth 6
    $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Post), "$Ollama/api/chat"
    $req.Content = New-Object System.Net.Http.StringContent($json, [Text.Encoding]::UTF8, "application/json")
    $script:acc = ""
    $script:respTask = $http.SendAsync($req, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead)
}

function Get-CleanReply([string]$t) {
    $t = $t -replace '(?s)<think>.*?</think>', ''
    $i = $t.IndexOf('<think>')
    if ($i -ge 0) { $t = $t.Substring(0, $i) }
    return $t.Trim()
}

function Finish-Reply([string]$text, [bool]$kaydet) {
    if ($script:reader) { try { $script:reader.Dispose() } catch {} }
    $script:reader = $null; $script:lineTask = $null; $script:respTask = $null
    $script:busy = $false
    Stop-Thinking
    if ([string]::IsNullOrWhiteSpace($text)) { $text = "Bir şey diyemedim abi, bir daha sorar mısın?"; $kaydet = $false }
    if ($script:waitText) { $script:waitText.Text = $text }
    if ($kaydet) { [void]$script:history.Add(@{ role = "assistant"; content = $text }); Save-History }
    $Scroll.ScrollToEnd()
}

function Send-Message([string]$text) {
    if ([string]::IsNullOrWhiteSpace($text) -or $script:busy) { return }
    $script:busy = $true
    [void](Add-Bubble "user" $text)
    [void]$script:history.Add(@{ role = "user"; content = $text })
    $script:waitText = Add-Bubble "bot" "..."
    Start-Thinking
    Send-ToBrain
}

function Open-Chat {
    $Chat.Visibility = "Visible"
    $script:chatOpen = $true
    Set-EyeSize 1.6
    $win.Activate() | Out-Null
    $Input.Focus() | Out-Null
}
function Close-Chat {
    $Chat.Visibility = "Collapsed"
    $script:chatOpen = $false
    Set-EyeSize 1.0
}

# Eski sohbetten son birkaç mesajı göster
$sonlar = @($script:history | Select-Object -Last 8)
if ($sonlar.Count -eq 0) {
    [void](Add-Bubble "bot" "Selam Hüseyin Abi! Köşedeyim, gözüm üstünde 👀 Ne var ne yok?")
} else {
    foreach ($m in $sonlar) { [void](Add-Bubble $m.role $m.content) }
}

# --- Olaylar ---
$EyesBox.Add_MouseEnter({ Set-EyeSize 1.6 })
$EyesBox.Add_MouseLeave({ if (-not $script:chatOpen) { Set-EyeSize 1.0 } })
$EyesBox.Add_MouseLeftButtonUp({ if ($script:chatOpen) { Close-Chat } else { Open-Chat } })
$CloseBtn.Add_MouseLeftButtonUp({ Close-Chat })
$Input.Add_KeyDown({
    if ($_.Key -eq "Return") { $t = $Input.Text; $Input.Text = ""; Send-Message $t; $_.Handled = $true }
    elseif ($_.Key -eq "Escape") { Close-Chat }
})

# Sağ tık menüsü
$menu = New-Object System.Windows.Controls.ContextMenu
$lnk = Join-Path ([Environment]::GetFolderPath("Startup")) "Köşe Yardımcısı.lnk"
$eskiLnk = Join-Path ([Environment]::GetFolderPath("Startup")) "Abi Jarvis.lnk"
if ((Test-Path $eskiLnk) -and -not (Test-Path $lnk)) { Rename-Item $eskiLnk $lnk -ErrorAction SilentlyContinue }   # eski isimli kısayolu taşı

$miClear = New-Object System.Windows.Controls.MenuItem
$miClear.Header = "Sohbeti temizle"
$miClear.Add_Click({ $script:history.Clear(); Save-History; $Msgs.Children.Clear(); [void](Add-Bubble "bot" "Sayfayı temizledim abi, baştan başlayalım 😎") })
[void]$menu.Items.Add($miClear)

$miStart = New-Object System.Windows.Controls.MenuItem
$miStart.Header = "Windows açılınca başlat"
$miStart.IsCheckable = $true
$miStart.IsChecked = (Test-Path $lnk)
$miStart.Add_Click({
    if ($miStart.IsChecked) {
        $sh = New-Object -ComObject WScript.Shell
        $s = $sh.CreateShortcut($lnk)
        $s.TargetPath = Join-Path $ScriptDir "AbiJarvis.bat"
        $s.WorkingDirectory = $ScriptDir
        $s.WindowStyle = 7
        $s.Save()
    } else {
        Remove-Item $lnk -ErrorAction SilentlyContinue
    }
})
[void]$menu.Items.Add($miStart)

$miUpd = New-Object System.Windows.Controls.MenuItem
$miUpd.Header = "Güncellemeleri kontrol et"
$miUpd.Add_Click({
    Start-Process powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$(Join-Path $ScriptDir 'Baslat.ps1')`" -Elle" -WindowStyle Hidden
    $win.Close()
})
[void]$menu.Items.Add($miUpd)

$miExit = New-Object System.Windows.Controls.MenuItem
$miExit.Header = "Kapat"
$miExit.Add_Click({ $win.Close() })
[void]$menu.Items.Add($miExit)
$EyesBox.ContextMenu = $menu

# --- Zamanlayıcılar ---
# 1) Göz kırpma
$blink = New-Object System.Windows.Threading.DispatcherTimer
$blink.Interval = [TimeSpan]::FromSeconds(3)
$blink.Add_Tick({
    foreach ($lid in @($LidL, $LidR)) {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation -ArgumentList 1.0, 0.08, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(90)))
        $a.AutoReverse = $true
        $lid.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $a)
    }
    $blink.Interval = [TimeSpan]::FromMilliseconds((Get-Random -Minimum 2500 -Maximum 6500))
})
$blink.Start()

# 2) Gözler fareyi takip etsin + tam ekranda gizlen
$script:tick = 0
$follow = New-Object System.Windows.Threading.DispatcherTimer
$follow.Interval = [TimeSpan]::FromMilliseconds(40)
$follow.Add_Tick({
    $p = [System.Windows.Forms.Cursor]::Position
    foreach ($pair in @(@($EyeL, $PupilL), @($EyeR, $PupilR))) {
        $eye = $pair[0]; $pup = $pair[1]
        try { $c = $eye.PointToScreen((New-Object System.Windows.Point ($eye.ActualWidth / 2), ($eye.ActualHeight / 2))) } catch { continue }
        $dx = $p.X - $c.X; $dy = $p.Y - $c.Y
        $d = [math]::Sqrt($dx * $dx + $dy * $dy); if ($d -lt 1) { $d = 1 }
        $m = [math]::Min(11, $d / 25)
        $pup.X = $dx / $d * $m; $pup.Y = $dy / $d * $m
    }
    $script:tick++
    if ($script:tick % 20 -eq 0) {
        # Video/oyun tam ekransa görünmez ol, tıklamaları da engelleme
        if (-not $script:chatOpen -and [AbiWin]::TamEkranVar()) {
            if ($win.Opacity -ne 0) { $win.Opacity = 0; $win.IsHitTestVisible = $false }
        } elseif ($win.Opacity -ne 1) {
            $win.Opacity = 1; $win.IsHitTestVisible = $true
        }
    }
})
$follow.Start()

# 3) Beyinden gelen cevabı akıt
$poll = New-Object System.Windows.Threading.DispatcherTimer
$poll.Interval = [TimeSpan]::FromMilliseconds(60)
$poll.Add_Tick({
    # a) Sunucu cevap vermeye başladı mı?
    if ($script:respTask -and $script:respTask.IsCompleted) {
        $t = $script:respTask; $script:respTask = $null
        if ($t.IsFaulted -or $t.IsCanceled) { Finish-Reply "Beynime ulaşamadım abi 😅 Ollama açık mı bir bakar mısın?" $false; return }
        $resp = $t.Result
        if (-not $resp.IsSuccessStatusCode) {
            $err = $resp.Content.ReadAsStringAsync().Result
            if (-not $script:noThink -and $err -match "think") { $script:noThink = $true; Send-ToBrain; return }
            Finish-Reply "Bir terslik oldu abi: $err" $false; return
        }
        $stream = $resp.Content.ReadAsStreamAsync().Result
        $script:reader = New-Object System.IO.StreamReader($stream, [Text.Encoding]::UTF8)
        $script:lineTask = $script:reader.ReadLineAsync()
    }
    # b) Gelen satırları işle
    $guncel = $false
    while ($script:lineTask -and $script:lineTask.IsCompleted) {
        if ($script:lineTask.IsFaulted) { Finish-Reply (Get-CleanReply $script:acc) $true; return }
        $line = $script:lineTask.Result
        if ($null -eq $line) { Finish-Reply (Get-CleanReply $script:acc) $true; return }
        $obj = $null
        if ($line.Trim()) { try { $obj = $line | ConvertFrom-Json } catch {} }
        if ($obj -and $obj.error) {
            if (-not $script:noThink -and $obj.error -match "think") { $script:noThink = $true; $script:reader.Dispose(); $script:reader = $null; $script:lineTask = $null; Send-ToBrain; return }
            Finish-Reply "Bir terslik oldu abi: $($obj.error)" $false; return
        }
        if ($obj -and $obj.message -and $obj.message.content) {
            if ($script:acc -eq "") { Stop-Thinking }
            $script:acc += $obj.message.content
            $guncel = $true
        }
        if ($obj -and $obj.done) { Finish-Reply (Get-CleanReply $script:acc) $true; return }
        $script:lineTask = $script:reader.ReadLineAsync()
    }
    if ($guncel -and $script:waitText) {
        $g = Get-CleanReply $script:acc
        if ($g) { $script:waitText.Text = $g; $Scroll.ScrollToEnd() }
    }
})
$poll.Start()

$win.Add_Closed({ Save-History; try { $mtx.ReleaseMutex() } catch {} })

# --- Çalıştır ---
$app = New-Object System.Windows.Application
$app.ShutdownMode = "OnMainWindowClose"
[void]$app.Run($win)

# ==SON== KOSE-YARDIMCISI (bu satır güncelleme kontrolü için, silme)
