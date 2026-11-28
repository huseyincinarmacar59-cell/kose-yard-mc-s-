﻿# ==========================================================
#  KÖŞE YARDIMCISI — Hüseyin Abi'nin köşedeki kankası
#  Beyin: bilgisayardaki Ollama (hızlı, sunucu beklemez)
#  NOT: Veri klasörü bilerek "AbiJarvis" kaldı, geçmiş kaybolmasın diye.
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

    // Ekranın görüntüsünü alıp her hücrenin ne kadar "kalabalık" olduğunu ölçer.
    // Düşük puan = sakin/boş alan (ikon, yazı, pencere kenarı yok).
    public static int SonW, SonH;
    public static double[] Bosluk(int cols, int rows) {
        var b = System.Windows.Forms.Screen.PrimaryScreen.Bounds;
        SonW = b.Width; SonH = b.Height;
        var res = new double[cols * rows];
        using (var bmp = new System.Drawing.Bitmap(b.Width, b.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb)) {
            using (var g = System.Drawing.Graphics.FromImage(bmp)) { g.CopyFromScreen(b.Left, b.Top, 0, 0, b.Size); }
            var rect = new System.Drawing.Rectangle(0, 0, b.Width, b.Height);
            var d = bmp.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            int stride = d.Stride;
            var px = new byte[stride * b.Height];
            Marshal.Copy(d.Scan0, px, 0, px.Length);
            bmp.UnlockBits(d);
            int cw = b.Width / cols, ch = b.Height / rows, st = 3;
            for (int r = 0; r < rows; r++) {
                for (int c = 0; c < cols; c++) {
                    double sum = 0; int n = 0;
                    for (int y = r * ch; y < (r + 1) * ch - st; y += st) {
                        for (int x = c * cw; x < (c + 1) * cw - st; x += st) {
                            double l0 = Lum(px, stride, x, y), l1 = Lum(px, stride, x + st, y), l2 = Lum(px, stride, x, y + st);
                            sum += Math.Abs(l0 - l1) + Math.Abs(l0 - l2); n++;
                        }
                    }
                    res[r * cols + c] = n > 0 ? sum / n : 1e9;
                }
            }
        }
        return res;
    }
    static double Lum(byte[] p, int s, int x, int y) { int i = y * s + x * 4; return 0.114 * p[i] + 0.587 * p[i + 1] + 0.299 * p[i + 2]; }
}
"@

$ScriptDir = $PSScriptRoot

# --- Dosyalar ---
$Ollama   = "http://127.0.0.1:11434"
$DataDir  = Join-Path $env:APPDATA "AbiJarvis"
$CfgFile  = Join-Path $DataDir "ayarlar.json"
$HistFile = Join-Path $DataDir "gecmis.json"
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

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

function Get-InstalledModels {
    try { return @(($http.GetStringAsync("$Ollama/api/tags").Result | ConvertFrom-Json).models | ForEach-Object { $_.name }) } catch { return @() }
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

# --- Ayarlar (eski ayarlar korunur, eksikler eklenir) ---
$script:cfg = @{}
if (Test-Path $CfgFile) {
    try {
        $j = Get-Content $CfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $j.PSObject.Properties | ForEach-Object { $script:cfg[$_.Name] = $_.Value }
    } catch {}
}
$varsayilan = [ordered]@{
    ad = "Köşe Yardımcısı"; hitap = "Hüseyin Abi"; tarz = "Kanka"
    renk = "Mavi"; gezinme = $true; gezinmeDk = 1; tamEkranGizle = $true
    konumX = 14; konumY = 14; sabit = $false
}
foreach ($k in $varsayilan.Keys) { if ($null -eq $script:cfg[$k]) { $script:cfg[$k] = $varsayilan[$k] } }
$eskiVarsayilanlar = @("qwen3:8b", "qwen3:4b")
if ($null -eq $script:cfg["modelOtomatik"]) { $script:cfg["modelOtomatik"] = (-not $script:cfg["model"]) -or ($eskiVarsayilanlar -contains $script:cfg["model"]) }
if ($script:cfg["modelOtomatik"]) {
    if ((Get-VramGB) -ge 7) { $script:cfg["model"] = "qwen3.5:9b" } else { $script:cfg["model"] = "qwen3.5:4b" }
}
$script:cfg["ayarSurumu"] = 2

function Save-Config { $script:cfg | ConvertTo-Json | Set-Content $CfgFile -Encoding UTF8 }

if ((Get-InstalledModels) -notcontains $script:cfg.model) {
    [System.Windows.MessageBox]::Show("Yeni ve daha akıllı beynimi ($($script:cfg.model)) bir kereliğine indireceğim, birkaç GB tutar. Siyah pencere kapanınca hazırım.", "Köşe Yardımcısı") | Out-Null
    if ($exe) { Start-Process $exe -ArgumentList "pull $($script:cfg.model)" -Wait }
}
Save-Config

# --- Sürüm ---
$Surum = "?"
$surumDosya = Join-Path $ScriptDir "surum.txt"
if (Test-Path $surumDosya) { $Surum = (Get-Content $surumDosya -Raw).Trim() }

# --- Modeli şimdiden belleğe yükle (ilk mesajda bekleme olmasın) ---
function Start-Warmup {
    try {
        $isit = @{ model = $script:cfg.model; keep_alive = "60m" } | ConvertTo-Json
        $null = $http.PostAsync("$Ollama/api/generate", (New-Object System.Net.Http.StringContent($isit, [Text.Encoding]::UTF8, "application/json")))
    } catch {}
}
Start-Warmup

# --- Kişilik (ayarlardan üretilir) ---
function Get-SystemPrompt {
    $ad = $script:cfg.ad; $h = $script:cfg.hitap
    switch ($script:cfg.tarz) {
        "Ciddi"  { $t = "Jarvis gibi kibar, net ve profesyonel konuş. Kısa ve öz ol, espri yapma." }
        "Samimi" { $t = "Sıcak, arkadaşça ve güler yüzlü konuş ama toparlanmış ol." }
        default  { $t = "Yakın bir kanka gibi rahat, esprili ve doğal konuş. Resmi olma." }
    }
    return @"
Senin adın $ad. Konuştuğun kişi $h. Onun bilgisayarında çalışan kişisel asistanısın.
Kurallar:
- Her zaman doğal, düzgün Türkçe konuş. Çeviri gibi ya da tuhaf ünlemlerle ("Ahit!", "Ahhhh") konuşma.
- Karşındakiyle doğrudan "sen" diye konuş, ona "$h" diye seslen. Kendinden ya da ondan üçüncü şahıs olarak bahsetme.
- $t
- Cevapların kısa olsun: genelde 1-2 cümle. Her cevabın sonuna soru ekleme.
- Sana laf atılırsa alınma, esprili bir cevap ver.
- İnternete erişimin yok. Güncel fiyat, haber, maç sonucu sorulursa bilmediğini dürüstçe söyle, uydurma.
- Ekranda köşelere gitme işini sen değil program yapıyor; köşe isterse "sağ alta git" gibi yazmasını söyle.
"@
}

# Küçük modeller örnekle çok daha iyi anlıyor: üslubu gösteren örnek konuşma
function Get-ExampleTurns {
    $h = $script:cfg.hitap
    switch ($script:cfg.tarz) {
        "Ciddi" { return @(
            @{ role = "user"; content = "naber" },
            @{ role = "assistant"; content = "İyiyim $h, teşekkürler. Size nasıl yardımcı olabilirim?" }) }
        default { return @(
            @{ role = "user"; content = "naber" },
            @{ role = "assistant"; content = "İyidir $h, köşede seni bekliyordum. Sende ne var ne yok?" },
            @{ role = "user"; content = "sen bayağı salaksın he" },
            @{ role = "assistant"; content = "Ayıp ettin $h ama haklısın, bazen saçmalıyorum. Ne istediğini söyle, düzgünce halledeyim." }) }
    }
}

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
$BOX = 110   # rozet kutusunun boyutu (büyüyünce de sığsın diye)
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Köşe Yardımcısı" Width="$BOX" Height="$BOX"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" ResizeMode="NoResize">
  <Canvas>
    <Grid x:Name="EyesBox" Width="$BOX" Height="$BOX">
      <Grid x:Name="Badge" Width="58" Height="58" RenderTransformOrigin="0.5,0.5" Cursor="Hand">
        <Grid.RenderTransform><ScaleTransform x:Name="EyesScale" ScaleX="1" ScaleY="1"/></Grid.RenderTransform>
        <Ellipse x:Name="Disk" Fill="#0A0B10" StrokeThickness="1.5">
          <Ellipse.Effect><DropShadowEffect x:Name="DiskGlow" BlurRadius="16" ShadowDepth="0" Opacity="0.75"/></Ellipse.Effect>
        </Ellipse>
        <Canvas Width="58" Height="58">
          <Canvas.RenderTransform><TranslateTransform x:Name="Look"/></Canvas.RenderTransform>
          <Ellipse x:Name="EyeL" Canvas.Left="17" Canvas.Top="21" Width="9" Height="16" RenderTransformOrigin="0.5,0.5">
            <Ellipse.RenderTransform><ScaleTransform x:Name="LidL" ScaleX="1" ScaleY="1"/></Ellipse.RenderTransform>
            <Ellipse.Effect><DropShadowEffect x:Name="GlowL" BlurRadius="10" ShadowDepth="0" Opacity="0.9"/></Ellipse.Effect>
          </Ellipse>
          <Ellipse x:Name="EyeR" Canvas.Left="32" Canvas.Top="21" Width="9" Height="16" RenderTransformOrigin="0.5,0.5">
            <Ellipse.RenderTransform><ScaleTransform x:Name="LidR" ScaleX="1" ScaleY="1"/></Ellipse.RenderTransform>
            <Ellipse.Effect><DropShadowEffect x:Name="GlowR" BlurRadius="10" ShadowDepth="0" Opacity="0.9"/></Ellipse.Effect>
          </Ellipse>
        </Canvas>
      </Grid>
    </Grid>

    <Border x:Name="Panel" Width="380" Height="450" CornerRadius="18" Background="#F007111F"
            BorderThickness="1.5" Visibility="Collapsed">
      <Border.Effect><DropShadowEffect x:Name="PanelGlow" BlurRadius="25" ShadowDepth="0" Opacity="0.6"/></Border.Effect>
      <DockPanel Margin="14">
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <TextBlock x:Name="CloseBtn" Text="✕" DockPanel.Dock="Right" Foreground="#7FBFFF" FontSize="16" Cursor="Hand" Margin="10,0,0,0"/>
          <TextBlock x:Name="GearBtn" Text="⚙" DockPanel.Dock="Right" Foreground="#7FBFFF" FontSize="17" Cursor="Hand" ToolTip="Ayarlar"/>
          <StackPanel>
            <TextBlock x:Name="TitleText" Foreground="#9FD4FF" FontSize="16" FontWeight="Bold" FontFamily="Segoe UI"/>
            <TextBlock x:Name="ModelText" Foreground="#5A8DBF" FontSize="11" FontFamily="Segoe UI"/>
          </StackPanel>
        </DockPanel>
        <Grid>
          <DockPanel x:Name="ChatView">
            <Border DockPanel.Dock="Bottom" CornerRadius="12" Background="#14243A" BorderBrush="#2A5A8F" BorderThickness="1" Margin="0,10,0,0">
              <TextBox x:Name="MsgBox" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="#7FC8FF"
                       FontSize="14" FontFamily="Segoe UI" Padding="10,8" TextWrapping="Wrap"/>
            </Border>
            <ScrollViewer x:Name="Scroll" VerticalScrollBarVisibility="Auto">
              <StackPanel x:Name="Msgs"/>
            </ScrollViewer>
          </DockPanel>

          <ScrollViewer x:Name="SettingsView" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel>
              <StackPanel.Resources>
                <Style TargetType="TextBlock"><Setter Property="Foreground" Value="#9FC9EE"/><Setter Property="FontSize" Value="12"/><Setter Property="Margin" Value="0,8,0,3"/><Setter Property="FontFamily" Value="Segoe UI"/></Style>
                <Style TargetType="TextBox"><Setter Property="Background" Value="#14243A"/><Setter Property="Foreground" Value="White"/><Setter Property="BorderBrush" Value="#2A5A8F"/><Setter Property="Padding" Value="6,4"/><Setter Property="FontSize" Value="13"/></Style>
                <Style TargetType="CheckBox"><Setter Property="Foreground" Value="#CFE8FF"/><Setter Property="Margin" Value="0,10,0,0"/><Setter Property="FontSize" Value="13"/></Style>
                <Style TargetType="ComboBox"><Setter Property="FontSize" Value="13"/></Style>
              </StackPanel.Resources>
              <TextBlock Text="Asistanın adı"/>
              <TextBox x:Name="SetAd"/>
              <TextBlock Text="Sana nasıl hitap etsin"/>
              <TextBox x:Name="SetHitap"/>
              <TextBlock Text="Konuşma tarzı"/>
              <ComboBox x:Name="SetTarz"/>
              <TextBlock Text="Beyin (model)"/>
              <ComboBox x:Name="SetModel" IsEditable="True"/>
              <TextBlock Text="Göz rengi"/>
              <ComboBox x:Name="SetRenk"/>
              <CheckBox x:Name="SetGez" Content="Ekranın en boş yerine gezsin"/>
              <TextBlock Text="Kaç dakikada bir yer değiştirsin"/>
              <ComboBox x:Name="SetGezDk"/>
              <CheckBox x:Name="SetTamEkran" Content="Tam ekran video/oyunda gizlensin"/>
              <Button x:Name="SaveBtn" Content="Kaydet" Margin="0,16,0,4" Padding="0,8" FontSize="14" FontWeight="Bold"
                      Background="#1F4E8C" Foreground="White" BorderBrush="#3FA9FF" Cursor="Hand"/>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </DockPanel>
    </Border>
  </Canvas>
</Window>
"@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
foreach ($n in "EyesBox","Badge","EyesScale","Disk","DiskGlow","Look","EyeL","EyeR","LidL","LidR","GlowL","GlowR",
               "Panel","PanelGlow","CloseBtn","GearBtn","TitleText","ModelText","ChatView","MsgBox","Scroll","Msgs",
               "SettingsView","SetAd","SetHitap","SetTarz","SetModel","SetRenk","SetGez","SetGezDk","SetTamEkran","SaveBtn") {
    Set-Variable -Name $n -Value $win.FindName($n) -Scope Script
}

# --- Yardımcılar ---
function Get-Brush($hex) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex) }

$Renkler = [ordered]@{ "Mavi" = "#3FB6FF"; "Turuncu" = "#FF9A2E"; "Yeşil" = "#3DFF9A"; "Mor" = "#B57BFF"; "Kırmızı" = "#FF4D5E" }

function Set-Theme {
    $hex = $Renkler[[string]$script:cfg.renk]; if (-not $hex) { $hex = $Renkler["Mavi"] }
    $c = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
    $EyeL.Fill = Get-Brush $hex; $EyeR.Fill = Get-Brush $hex
    $GlowL.Color = $c; $GlowR.Color = $c; $DiskGlow.Color = $c; $PanelGlow.Color = $c
    $Disk.Stroke = Get-Brush $hex; $Panel.BorderBrush = Get-Brush $hex
}

function Update-Header {
    $TitleText.Text = ([string]$script:cfg.ad).ToUpper([Globalization.CultureInfo]::GetCultureInfo("tr-TR"))
    $ModelText.Text = "v$Surum · beyin: $($script:cfg.model) · bilgisayarında çalışıyor"
}

function Start-Anim($target, $prop, [double]$to, [int]$ms) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = $to
    $a.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    $a.EasingFunction = New-Object System.Windows.Media.Animation.QuadraticEase
    $target.BeginAnimation($prop, $a)
}

function Set-EyeSize([double]$s) {
    Start-Anim $EyesScale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) $s 200
    Start-Anim $EyesScale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) $s 200
}

function Add-Bubble([string]$who, [string]$text) {
    $b = New-Object System.Windows.Controls.Border
    $b.CornerRadius = New-Object System.Windows.CornerRadius 12
    $b.Padding = New-Object System.Windows.Thickness 10,7,10,7
    $b.Margin  = New-Object System.Windows.Thickness 0,4,0,4
    $b.MaxWidth = 290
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
    foreach ($e in @($EyeL, $EyeR)) {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation -ArgumentList 1.0, 0.3, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(500)))
        $a.AutoReverse = $true
        $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $e.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
    }
}
function Stop-Thinking {
    foreach ($e in @($EyeL, $EyeR)) { $e.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null) }
}

# --- Konum / panel yerleşimi ---
# homeL/homeT: rozet kutusunun ekrandaki sol-üst köşesi (WPF birimi)
$script:homeL = [double]$script:cfg.konumX
$script:homeT = [double]$script:cfg.konumY
$script:panelOpen = $false
$script:hover = $false

function Get-WorkArea { return [System.Windows.SystemParameters]::WorkArea }

function Limit-Home {
    $wa = Get-WorkArea
    $script:homeL = [math]::Max($wa.Left, [math]::Min($script:homeL, $wa.Right - $BOX))
    $script:homeT = [math]::Max($wa.Top,  [math]::Min($script:homeT, $wa.Bottom - $BOX))
}

function Set-Layout {
    if (-not $script:panelOpen) {
        $win.Left = $script:homeL; $win.Top = $script:homeT
        $win.Width = $BOX; $win.Height = $BOX
        [System.Windows.Controls.Canvas]::SetLeft($EyesBox, 0); [System.Windows.Controls.Canvas]::SetTop($EyesBox, 0)
        return
    }
    # Panel, rozetin ekranda boş tarafına açılır
    $wa = Get-WorkArea
    $pw = 380; $ph = 450
    $cx = $script:homeL + $BOX / 2; $cy = $script:homeT + $BOX / 2
    if ($cx -lt ($wa.Left + $wa.Width / 2)) { $px = $script:homeL + $BOX } else { $px = $script:homeL - $pw }
    $py = [math]::Max($wa.Top, [math]::Min($cy - $ph / 2, $wa.Bottom - $ph))
    $x0 = [math]::Min($script:homeL, $px); $y0 = [math]::Min($script:homeT, $py)
    $x1 = [math]::Max($script:homeL + $BOX, $px + $pw); $y1 = [math]::Max($script:homeT + $BOX, $py + $ph)
    $win.Left = $x0; $win.Top = $y0; $win.Width = $x1 - $x0; $win.Height = $y1 - $y0
    [System.Windows.Controls.Canvas]::SetLeft($EyesBox, $script:homeL - $x0); [System.Windows.Controls.Canvas]::SetTop($EyesBox, $script:homeT - $y0)
    [System.Windows.Controls.Canvas]::SetLeft($Panel, $px - $x0);             [System.Windows.Controls.Canvas]::SetTop($Panel, $py - $y0)
}

# Yumuşak kayma
$script:mv = $null
$mover = New-Object System.Windows.Threading.DispatcherTimer
$mover.Interval = [TimeSpan]::FromMilliseconds(15)
$mover.Add_Tick({
    $m = $script:mv
    $m.step = $m.step + 1
    $t = [math]::Min(1.0, $m.step / 45.0)
    if ($t -lt 0.5) { $e = 2 * $t * $t } else { $e = 1 - [math]::Pow(-2 * $t + 2, 2) / 2 }
    $script:homeL = $m.fx + ($m.tx - $m.fx) * $e
    $script:homeT = $m.fy + ($m.ty - $m.fy) * $e
    if ($script:panelOpen) { Set-Layout } else { $win.Left = $script:homeL; $win.Top = $script:homeT }
    if ($t -ge 1.0) {
        $mover.Stop()
        $script:cfg.konumX = [math]::Round($script:homeL); $script:cfg.konumY = [math]::Round($script:homeT)
        Save-Config
    }
})
function Move-Home([double]$x, [double]$y) {
    $script:mv = @{ fx = $script:homeL; fy = $script:homeT; tx = $x; ty = $y; step = 0 }
    $mover.Start()
}

# Ekranın 4 köşesinden en boş olanını bul (kendini bir an gizleyip ekrana bakar)
function Find-EmptySpot {
    $cols = 16; $rows = 9
    $sc = [AbiWin]::Bosluk($cols, $rows)
    $wa = Get-WorkArea
    $ratio = [AbiWin]::SonW / [System.Windows.SystemParameters]::PrimaryScreenWidth
    $cwD = [AbiWin]::SonW / $cols / $ratio; $chD = [AbiWin]::SonH / $rows / $ratio
    $pad = 14
    $koseler = @(
        @{ x = $wa.Left + $pad;          y = $wa.Top + $pad },
        @{ x = $wa.Right - $BOX - $pad;  y = $wa.Top + $pad },
        @{ x = $wa.Left + $pad;          y = $wa.Bottom - $BOX - $pad },
        @{ x = $wa.Right - $BOX - $pad;  y = $wa.Bottom - $BOX - $pad }
    )
    # Her köşenin puanı = rozetin oturacağı alandaki hücrelerin ortalama kalabalığı
    foreach ($k in $koseler) {
        $c0 = [math]::Max(0, [math]::Floor($k.x / $cwD)); $c1 = [math]::Min($cols - 1, [math]::Floor(($k.x + $BOX) / $cwD))
        $r0 = [math]::Max(0, [math]::Floor($k.y / $chD)); $r1 = [math]::Min($rows - 1, [math]::Floor(($k.y + $BOX) / $chD))
        $sum = 0; $n = 0
        for ($r = $r0; $r -le $r1; $r++) { for ($c = $c0; $c -le $c1; $c++) { $sum += $sc[$r * $cols + $c]; $n++ } }
        if ($n -gt 0) { $k.s = $sum / $n } else { $k.s = 1e9 }
        $k.d = [math]::Abs($k.x - $script:homeL) + [math]::Abs($k.y - $script:homeT)
    }
    $simdiki = ($koseler | Sort-Object { $_.d } | Select-Object -First 1)
    $best    = ($koseler | Sort-Object { $_.s } | Select-Object -First 1)
    # Şu an köşede değilse en boş köşeye git; köşedeyse sadece belirgin şekilde daha boş bir köşe varsa geçsin
    if ($simdiki.d -gt 5 -or $best.s -lt $simdiki.s * 0.85) {
        if ([math]::Abs($best.x - $script:homeL) + [math]::Abs($best.y - $script:homeT) -gt 2) { Move-Home $best.x $best.y }
    }
}

$script:capWait = 0
$capTimer = New-Object System.Windows.Threading.DispatcherTimer
$capTimer.Interval = [TimeSpan]::FromMilliseconds(140)
$capTimer.Add_Tick({
    $capTimer.Stop()
    try { Find-EmptySpot } catch {}
    $win.Opacity = 1
})
function Start-Wander {
    if ($script:panelOpen -or $script:hover -or $win.Opacity -eq 0 -or -not $script:cfg.gezinme -or $script:cfg.sabit) { return }
    $win.Opacity = 0          # kendini görüntüye katmasın diye bir an kaybolur (göz kırpar gibi)
    $capTimer.Start()
}

# --- Sohbet (cevap kelime kelime akar) ---
$script:respTask = $null
$script:reader   = $null
$script:lineTask = $null
$script:acc      = ""
$script:busy     = $false
$script:waitText = $null
$script:noThink  = $false

function Send-ToBrain {
    $msgs = New-Object System.Collections.ArrayList
    [void]$msgs.Add(@{ role = "system"; content = (Get-SystemPrompt) })
    foreach ($m in (Get-ExampleTurns)) { [void]$msgs.Add($m) }
    foreach ($m in @($script:history | Select-Object -Last 20)) { [void]$msgs.Add($m) }
    $body = @{ model = $script:cfg.model; messages = $msgs; stream = $true; keep_alive = "60m"; options = @{ temperature = 0.6; top_p = 0.9; repeat_penalty = 1.1 } }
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
    if ([string]::IsNullOrWhiteSpace($text)) { $text = "Bir şey diyemedim, bir daha sorar mısın?"; $kaydet = $false }
    if ($script:waitText) { $script:waitText.Text = $text }
    if ($kaydet) { [void]$script:history.Add(@{ role = "assistant"; content = $text }); Save-History }
    $Scroll.ScrollToEnd()
}

function Get-Corner([string]$h, [string]$v) {
    $wa = Get-WorkArea; $pad = 14
    if ($h -eq "sol") { $x = $wa.Left + $pad } else { $x = $wa.Right - $BOX - $pad }
    if ($v -eq "ust") { $y = $wa.Top + $pad }  else { $y = $wa.Bottom - $BOX - $pad }
    return @($x, $y)
}

# "sağ alta git", "sol üst köşeye geç", "gez" gibi komutları yapay zekaya sormadan anında yapar
function Invoke-KoseKomut([string]$text) {
    $t = $text.ToLower([Globalization.CultureInfo]::GetCultureInfo("tr-TR"))
    $hitap = $script:cfg.hitap
    $t = $t -replace 'sa[gğ]\s?ol\w*', ''   # "sağol" teşekkürdür, komut değil
    $h = $null; $v = $null
    if ($t -match 'sol') { $h = "sol" } elseif ($t -match 'sağ|sag') { $h = "sag" }
    if ($t -match 'üst|ust|yukarı|yukari') { $v = "ust" } elseif ($t -match 'alt|aşağı|asagi') { $v = "alt" }
    $emir = $t -match 'git|geç|gec|kay|taşın|tasin|ışınlan|isinlan|otur|gel|köşe|kose|dur|dedim|tarafa|yana'
    if ($emir -and ($h -or $v) -and -not ($h -and $v)) {
        $wa = Get-WorkArea
        if (-not $h) { if (($script:homeL + $BOX / 2) -lt ($wa.Left + $wa.Width / 2)) { $h = "sol" } else { $h = "sag" } }
        if (-not $v) { if (($script:homeT + $BOX / 2) -lt ($wa.Top + $wa.Height / 2)) { $v = "ust" } else { $v = "alt" } }
    }
    if ($h -and $v -and $emir) {
        $k = Get-Corner $h $v
        Move-Home $k[0] $k[1]
        $script:cfg.sabit = $true; Save-Config
        $ad = @{ sol = "sol"; sag = "sağ" }[$h] + " " + @{ ust = "üst"; alt = "alt" }[$v]
        return "Tamam $hitap, $ad köşeye geçiyorum 👍 Sen söyleyene kadar burada kalırım; yine gezmemi istersen 'gez' demen yeter."
    }
    if ($t -match '\b(gez|gezebilirsin|serbest|dolaş|dolas|gezin)') {
        $script:cfg.sabit = $false; $script:cfg.gezinme = $true; Save-Config
        return "Tamam $hitap, yine köşeler arasında gezerim, en boş köşeyi kendim seçerim 😎"
    }
    return $null
}

function Send-Message([string]$text) {
    if ([string]::IsNullOrWhiteSpace($text) -or $script:busy) { return }
    [void](Add-Bubble "user" $text)
    $komut = Invoke-KoseKomut $text
    if ($komut) { [void](Add-Bubble "bot" $komut); return }
    $script:busy = $true
    [void]$script:history.Add(@{ role = "user"; content = $text })
    $script:waitText = Add-Bubble "bot" "..."
    Start-Thinking
    Send-ToBrain
}

# --- Ayarlar paneli ---
foreach ($x in "Kanka","Samimi","Ciddi") { [void]$SetTarz.Items.Add($x) }
foreach ($x in $Renkler.Keys) { [void]$SetRenk.Items.Add($x) }
foreach ($x in 1,2,5,10,30) { [void]$SetGezDk.Items.Add("$x dk") }

function Show-Settings {
    $SetAd.Text = $script:cfg.ad
    $SetHitap.Text = $script:cfg.hitap
    $SetTarz.SelectedItem = [string]$script:cfg.tarz
    $SetModel.Items.Clear()
    $liste = @(Get-InstalledModels) + @("qwen3.5:9b", "qwen3.5:4b") | Select-Object -Unique
    foreach ($x in $liste) { [void]$SetModel.Items.Add($x) }
    $SetModel.Text = $script:cfg.model
    $SetRenk.SelectedItem = [string]$script:cfg.renk
    $SetGez.IsChecked = [bool]$script:cfg.gezinme
    $SetGezDk.SelectedItem = "$($script:cfg.gezinmeDk) dk"
    $SetTamEkran.IsChecked = [bool]$script:cfg.tamEkranGizle
    $ChatView.Visibility = "Collapsed"; $SettingsView.Visibility = "Visible"
}
function Show-Chat {
    $SettingsView.Visibility = "Collapsed"; $ChatView.Visibility = "Visible"
    $MsgBox.Focus() | Out-Null
}

$SaveBtn.Add_Click({
    if ($SetAd.Text.Trim())    { $script:cfg.ad = $SetAd.Text.Trim() }
    if ($SetHitap.Text.Trim()) { $script:cfg.hitap = $SetHitap.Text.Trim() }
    if ($SetTarz.SelectedItem) { $script:cfg.tarz = [string]$SetTarz.SelectedItem }
    if ($SetRenk.SelectedItem) { $script:cfg.renk = [string]$SetRenk.SelectedItem }
    $script:cfg.gezinme = [bool]$SetGez.IsChecked
    $script:cfg.tamEkranGizle = [bool]$SetTamEkran.IsChecked
    if ($SetGezDk.SelectedItem) { $script:cfg.gezinmeDk = [int](([string]$SetGezDk.SelectedItem) -replace '\D', '') }
    $yeniModel = $SetModel.Text.Trim()
    $not = "Ayarları kaydettim 👍"
    if ($yeniModel -and $yeniModel -ne $script:cfg.model) {
        $script:cfg.model = $yeniModel
        $script:cfg.modelOtomatik = $false
        if ((Get-InstalledModels) -notcontains $yeniModel -and $exe) {
            Start-Process $exe -ArgumentList "pull $yeniModel"
            $not = "Ayarları kaydettim. Yeni beyni ($yeniModel) indiriyorum, siyah pencere kapanınca kullanabilirsin."
        } else { Start-Warmup }
    }
    Save-Config
    Set-Theme; Update-Header
    $wander.Interval = [TimeSpan]::FromMinutes([math]::Max(1, [int]$script:cfg.gezinmeDk))
    Show-Chat
    [void](Add-Bubble "bot" $not)
})

# --- Panel aç/kapa ---
function Open-Panel([bool]$ayarlar) {
    $script:panelOpen = $true
    $Panel.Visibility = "Visible"
    Set-Layout
    Set-EyeSize 1.5
    if ($ayarlar) { Show-Settings } else { Show-Chat }
    $win.Activate() | Out-Null
    if (-not $ayarlar) { $MsgBox.Focus() | Out-Null }
}
function Close-Panel {
    $Panel.Visibility = "Collapsed"
    $script:panelOpen = $false
    Set-Layout
    Set-EyeSize 1.0
}

# --- Başlangıç ---
Limit-Home
Set-Layout
Set-Theme
Update-Header

$sonlar = @($script:history | Select-Object -Last 8)
if ($sonlar.Count -eq 0) {
    [void](Add-Bubble "bot" "Selam $($script:cfg.hitap)! Köşedeyim, gözüm üstünde 👀 Ne var ne yok?")
} else {
    foreach ($m in $sonlar) { [void](Add-Bubble $m.role $m.content) }
}

# --- Olaylar ---
$Badge.Add_MouseEnter({ $script:hover = $true; Set-EyeSize 1.5 })
$Badge.Add_MouseLeave({ $script:hover = $false; if (-not $script:panelOpen) { Set-EyeSize 1.0 } })
$Badge.Add_MouseLeftButtonUp({ if ($script:panelOpen) { Close-Panel } else { Open-Panel $false } })
$CloseBtn.Add_MouseLeftButtonUp({ Close-Panel })
$GearBtn.Add_MouseLeftButtonUp({ if ($SettingsView.Visibility -eq "Visible") { Show-Chat } else { Show-Settings } })
$MsgBox.Add_PreviewKeyDown({
    if ($_.Key -eq "Return") { $t = $MsgBox.Text; $MsgBox.Text = ""; Send-Message $t; $_.Handled = $true }
    elseif ($_.Key -eq "Escape") { Close-Panel }
})

# Sağ tık menüsü
$menu = New-Object System.Windows.Controls.ContextMenu
$lnk = Join-Path ([Environment]::GetFolderPath("Startup")) "Köşe Yardımcısı.lnk"
$eskiLnk = Join-Path ([Environment]::GetFolderPath("Startup")) "Abi Jarvis.lnk"
if ((Test-Path $eskiLnk) -and -not (Test-Path $lnk)) { Rename-Item $eskiLnk $lnk -ErrorAction SilentlyContinue }

$miSet = New-Object System.Windows.Controls.MenuItem
$miSet.Header = "Ayarlar"
$miSet.Add_Click({ Open-Panel $true })
[void]$menu.Items.Add($miSet)

$miClear = New-Object System.Windows.Controls.MenuItem
$miClear.Header = "Sohbeti temizle"
$miClear.Add_Click({ $script:history.Clear(); Save-History; $Msgs.Children.Clear(); [void](Add-Bubble "bot" "Sayfayı temizledim, baştan başlayalım 😎") })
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
$Badge.ContextMenu = $menu

# --- Zamanlayıcılar ---
# 1) Göz kırpma
$blink = New-Object System.Windows.Threading.DispatcherTimer
$blink.Interval = [TimeSpan]::FromSeconds(3)
$blink.Add_Tick({
    foreach ($lid in @($LidL, $LidR)) {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation -ArgumentList 1.0, 0.1, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(80)))
        $a.AutoReverse = $true
        $lid.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $a)
    }
    $blink.Interval = [TimeSpan]::FromMilliseconds((Get-Random -Minimum 2500 -Maximum 6500))
})
$blink.Start()

# 2) Gözler fareye baksın + tam ekranda gizlen
$script:tick = 0
$follow = New-Object System.Windows.Threading.DispatcherTimer
$follow.Interval = [TimeSpan]::FromMilliseconds(40)
$follow.Add_Tick({
    $p = [System.Windows.Forms.Cursor]::Position
    try {
        $c = $Badge.PointToScreen((New-Object System.Windows.Point 29, 29))
        $dx = $p.X - $c.X; $dy = $p.Y - $c.Y
        $d = [math]::Sqrt($dx * $dx + $dy * $dy); if ($d -lt 1) { $d = 1 }
        $m = [math]::Min(5, $d / 40)
        $Look.X = $dx / $d * $m; $Look.Y = $dy / $d * $m
    } catch {}
    $script:tick++
    if ($script:tick % 20 -eq 0 -and -not $capTimer.IsEnabled) {
        if ($script:cfg.tamEkranGizle -and -not $script:panelOpen -and [AbiWin]::TamEkranVar()) {
            if ($win.Opacity -ne 0) { $win.Opacity = 0; $win.IsHitTestVisible = $false }
        } elseif ($win.Opacity -ne 1) {
            $win.Opacity = 1; $win.IsHitTestVisible = $true
        }
    }
})
$follow.Start()

# 3) Belirli aralıkla ekranın en boş yerine git
$wander = New-Object System.Windows.Threading.DispatcherTimer
$wander.Interval = [TimeSpan]::FromMinutes([math]::Max(1, [int]$script:cfg.gezinmeDk))
$wander.Add_Tick({ Start-Wander })
$wander.Start()

# 4) Beyinden gelen cevabı akıt
$poll = New-Object System.Windows.Threading.DispatcherTimer
$poll.Interval = [TimeSpan]::FromMilliseconds(60)
$poll.Add_Tick({
    if ($script:respTask -and $script:respTask.IsCompleted) {
        $t = $script:respTask; $script:respTask = $null
        if ($t.IsFaulted -or $t.IsCanceled) { Finish-Reply "Beynime ulaşamadım 😅 Ollama açık mı bir bakar mısın?" $false; return }
        $resp = $t.Result
        if (-not $resp.IsSuccessStatusCode) {
            $err = $resp.Content.ReadAsStringAsync().Result
            if (-not $script:noThink -and $err -match "think") { $script:noThink = $true; Send-ToBrain; return }
            Finish-Reply "Bir terslik oldu: $err" $false; return
        }
        $stream = $resp.Content.ReadAsStreamAsync().Result
        $script:reader = New-Object System.IO.StreamReader($stream, [Text.Encoding]::UTF8)
        $script:lineTask = $script:reader.ReadLineAsync()
    }
    $guncel = $false
    while ($script:lineTask -and $script:lineTask.IsCompleted) {
        if ($script:lineTask.IsFaulted) { Finish-Reply (Get-CleanReply $script:acc) $true; return }
        $line = $script:lineTask.Result
        if ($null -eq $line) { Finish-Reply (Get-CleanReply $script:acc) $true; return }
        $obj = $null
        if ($line.Trim()) { try { $obj = $line | ConvertFrom-Json } catch {} }
        if ($obj -and $obj.error) {
            if (-not $script:noThink -and $obj.error -match "think") { $script:noThink = $true; $script:reader.Dispose(); $script:reader = $null; $script:lineTask = $null; Send-ToBrain; return }
            Finish-Reply "Bir terslik oldu: $($obj.error)" $false; return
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

$win.Add_Closed({ Save-History; Save-Config; try { $mtx.ReleaseMutex() } catch {} })

# --- Çalıştır ---
$app = New-Object System.Windows.Application
$app.ShutdownMode = "OnMainWindowClose"
[void]$app.Run($win)

# ==SON== KOSE-YARDIMCISI (bu satır güncelleme kontrolü için, silme)
