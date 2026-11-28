# ==========================================================
#  KÖŞE YARDIMCISI — Başlatıcı + otomatik güncelleme
#  Her açılışta GitHub'a bakar, yeni sürüm varsa:
#   indirir → kontrol eder → eskisini yedekler → yeniyi açar.
#  Yeni sürüm açılamazsa otomatik olarak eskisine döner.
#  Sohbet geçmişi / ayarlar (%APPDATA%\AbiJarvis) ASLA değişmez.
# ==========================================================
param([switch]$Elle)

# ---- GitHub ayarı (repo adı değişirse sadece burası) ----
$Owner  = "huseyincinarmacar59-cell"
$Repo   = "kose-yard-mc-s-"
$Branch = "main"
# ---------------------------------------------------------

Add-Type -AssemblyName PresentationFramework, System.Net.Http
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Dir      = $PSScriptRoot
$AppFile  = Join-Path $Dir "AbiJarvis.ps1"
$VerFile  = Join-Path $Dir "surum.txt"
$DataDir  = Join-Path $env:APPDATA "AbiJarvis"
$YedekDir = Join-Path $DataDir "yedek"
$AtlaFile = Join-Path $DataDir "atlanan_surum.txt"
New-Item -ItemType Directory -Force -Path $YedekDir | Out-Null

function Msg($t) { [System.Windows.MessageBox]::Show($t, "Köşe Yardımcısı") | Out-Null }

# Uygulama açıksa (ya da "Güncellemeleri kontrol et" ile kapanıyorsa) bekle
for ($i = 0; $i -lt 20; $i++) {
    $m = $null
    if (-not [System.Threading.Mutex]::TryOpenExisting("AbiJarvisTekKopya", [ref]$m)) { break }
    $m.Dispose()
    if (-not $Elle) { exit }          # zaten açık, ikinci kopyaya gerek yok
    Start-Sleep -Milliseconds 300
}

function Get-Ver([string]$t) { try { return [version]($t.Trim()) } catch { return [version]"0.0.0" } }

$yerel = [version]"0.0.0"
if (Test-Path $VerFile) { $yerel = Get-Ver (Get-Content $VerFile -Raw) }

# ---- Güncelleme kontrolü ----
$guncellendi = $false
$yedekYolu = $null
$http = New-Object System.Net.Http.HttpClient
$http.Timeout = [TimeSpan]::FromSeconds(6)
$http.DefaultRequestHeaders.CacheControl = New-Object System.Net.Http.Headers.CacheControlHeaderValue
$http.DefaultRequestHeaders.CacheControl.NoCache = $true
$base = "https://raw.githubusercontent.com/$Owner/$Repo/$Branch"
$t = [DateTime]::UtcNow.Ticks

try {
    $uzakTxt = $http.GetStringAsync("$base/surum.txt?t=$t").Result
    $uzak = Get-Ver $uzakTxt
    $atla = $null
    if (Test-Path $AtlaFile) { $atla = Get-Ver (Get-Content $AtlaFile -Raw) }

    if ($uzak -gt $yerel -and $uzak -ne $atla) {
        $bytes = $http.GetByteArrayAsync("$base/AbiJarvis.ps1?t=$t").Result
        $text  = [Text.Encoding]::UTF8.GetString($bytes)

        # Dosya tam inmiş mi + kodda yazım hatası var mı?
        $tamam = $text.Contains("# ==SON== KOSE-YARDIMCISI")
        $tok = $null; $hatalar = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tok, [ref]$hatalar)
        if ($tamam -and $hatalar.Count -eq 0) {
            $yedekYolu = Join-Path $YedekDir ("AbiJarvis_v{0}.ps1" -f $yerel)
            if (Test-Path $AppFile) { Copy-Item $AppFile $yedekYolu -Force }
            $tmp = "$AppFile.yeni"
            [IO.File]::WriteAllBytes($tmp, $bytes)
            Move-Item $tmp $AppFile -Force
            Set-Content $VerFile $uzak.ToString() -Encoding ASCII
            $guncellendi = $true
        }
    } elseif ($Elle) {
        Msg "Zaten en güncel sürümdesin abi (v$yerel) 👍"
    }
} catch {
    if ($Elle) { Msg "GitHub'a ulaşamadım abi, internet yok gibi. Mevcut sürümle açıyorum." }
}

# Son 5 yedeği tut, gerisini temizle
Get-ChildItem $YedekDir -Filter "AbiJarvis_v*.ps1" | Sort-Object LastWriteTime -Descending | Select-Object -Skip 5 | Remove-Item -ErrorAction SilentlyContinue

# ---- Uygulamayı aç ----
function Start-App {
    Start-Process powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$AppFile`"" -WindowStyle Hidden -PassThru
}

$p = Start-App
if ($guncellendi) {
    # Yeni sürüm ilk 15 saniyede hata verip kapanırsa eskisine dön
    if ($p.WaitForExit(15000) -and $p.ExitCode -ne 0 -and $yedekYolu -and (Test-Path $yedekYolu)) {
        Copy-Item $yedekYolu $AppFile -Force
        Set-Content $VerFile $yerel.ToString() -Encoding ASCII
        Set-Content $AtlaFile $uzak.ToString() -Encoding ASCII   # bozuk sürümü bir daha deneme
        Msg "Yeni sürüm (v$uzak) açılmadı abi, eski sürüme döndüm. Sohbetlerin yerinde."
        $null = Start-App
    }
}
