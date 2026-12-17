# =====================================================================================
#  Gera os arquivos do release em .\dist:
#    Desunificador-e-SUS-<versao>-instalador.exe  (instalador de um clique)
#    Desunificador-e-SUS-<versao>.zip            (mesmos arquivos; instale com instalar.cmd)
#  O .exe é compilado a partir de instalador.cs com o csc.exe que já vem no Windows
#  (.NET Framework 4), com o ZIP embutido. Não precisa instalar nada para empacotar.
#  Uso: powershell -ExecutionPolicy Bypass -File .\empacotar.ps1
# =====================================================================================
$ErrorActionPreference = 'Stop'
$raiz = Split-Path -Parent $MyInvocation.MyCommand.Path
$versao = ([regex]::Match((Get-Content (Join-Path $raiz 'instalar.ps1') -Raw), "\`$Versao = '([^']+)'")).Groups[1].Value
if (-not $versao) { throw 'Não achei $Versao no instalar.ps1.' }
$dist = Join-Path $raiz 'dist'
if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
New-Item -ItemType Directory -Force $dist | Out-Null
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('desunif_' + [guid]::NewGuid().ToString('N').Substring(0, 6))
$stage = Join-Path $tmp 'p'
New-Item -ItemType Directory -Force $stage | Out-Null

try {
    $arquivos = 'instalar.cmd', 'instalar.ps1', 'desinstalar.ps1', 'desunificador.ps1', 'tela.html', 'desunificador.ico', 'README.md', 'TECNICO.md', 'LICENSE'
    foreach ($a in $arquivos) { Copy-Item (Join-Path $raiz $a) $stage }

    # ZIP
    $zip = Join-Path $dist "Desunificador-e-SUS-$versao.zip"
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip

    # EXE
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path $csc)) { $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
    $cs = Join-Path $tmp 'instalador.cs'
    (Get-Content (Join-Path $raiz 'instalador.cs') -Raw -Encoding UTF8) -replace '1\.0\.0\.0', "$versao.0" |
        Set-Content -Path $cs -Encoding UTF8
    $exe = Join-Path $dist "Desunificador-e-SUS-$versao-instalador.exe"
    & $csc /nologo /target:exe /platform:anycpu /optimize+ "/out:$exe" "/win32icon:$(Join-Path $raiz 'desunificador.ico')" `
        "/resource:$zip,pacote.zip" /reference:System.IO.Compression.dll $cs
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $exe)) { throw "csc falhou (código $LASTEXITCODE)." }
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Get-ChildItem $dist | ForEach-Object {
    $h = (Get-FileHash $_.FullName -Algorithm SHA256).Hash
    "{0}  {1:N0} bytes  SHA256 {2}" -f $_.Name, $_.Length, $h
}
