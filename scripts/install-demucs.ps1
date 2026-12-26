# Instala o Demucs (separação de voz/bateria/baixo/outros) para o AudioQC no Windows.
# Uso: botão direito neste arquivo → "Executar com o PowerShell".
# Cria %USERPROFILE%\.audioqc\venv (≈1 GB). Para desinstalar, apague essa pasta.
$ErrorActionPreference = "Stop"
$venv = Join-Path $env:USERPROFILE ".audioqc\venv"

$exe = $null; $exeArgs = @()
foreach ($c in @(@("py", "-3.12"), @("py", "-3.11"), @("py", "-3.10"), @("python"))) {
    $e = $c[0]; $a = @(); if ($c.Length -gt 1) { $a = @($c[1]) }
    try {
        $ver = & $e @a -c "import sys; print('%d.%d' % sys.version_info[:2])" 2>$null
        if ($ver -and [version]$ver -ge [version]"3.10") { $exe = $e; $exeArgs = $a; break }
    } catch {}
}
if (-not $exe) {
    Write-Host "Não achei o Python 3.10 ou mais novo."
    Write-Host "Instale pelo site python.org (marque 'Add python.exe to PATH') e rode de novo."
    Read-Host "Enter para fechar"; exit 1
}
Write-Host "Usando: $exe $exeArgs"
New-Item -ItemType Directory -Force -Path (Join-Path $env:USERPROFILE ".audioqc") | Out-Null
& $exe @exeArgs -m venv $venv
$vpy = Join-Path $venv "Scripts\python.exe"
& $vpy -m pip install --upgrade pip wheel
& $vpy -m pip install demucs soundfile

Write-Host "Baixando o modelo htdemucs (~80 MB, só na primeira vez) e testando…"
$tmp = Join-Path $env:TEMP ("audioqc-demucs-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$wav = Join-Path $tmp "teste.wav"
& $vpy -c "import math,wave,struct,sys; w=wave.open(sys.argv[1],'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(44100); w.writeframes(b''.join(struct.pack('<hh',v,v) for v in (int(8000*math.sin(2*math.pi*220*i/44100)) for i in range(44100*3)))); w.close()" $wav
& $vpy -m demucs.separate -n htdemucs --float32 -d cpu -o (Join-Path $tmp "out") $wav | Out-Null
Get-ChildItem (Join-Path $tmp "out\htdemucs\teste") | ForEach-Object { Write-Host "  $($_.Name)" }
Remove-Item -Recurse -Force $tmp
Write-Host ""
Write-Host "Demucs pronto em $venv"
Write-Host "No AudioQC: aba Controles -> Analisar instrumentos."
Read-Host "Enter para fechar"
