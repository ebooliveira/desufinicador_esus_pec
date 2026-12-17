# =====================================================================================
#  Desinstalador do Desunificador e-SUS PEC
#  Remove o programa, os atalhos e o registro no Windows.
#  NÃO apaga a pasta de dados (backups e registro), que fica em Documentos.
# =====================================================================================
param([switch]$Silencioso)

$ErrorActionPreference = 'Stop'
$Nome = 'Desunificador e-SUS'
$Pasta = Split-Path -Parent $MyInvocation.MyCommand.Path
$Dados = Join-Path ([Environment]::GetFolderPath('MyDocuments')) $Nome

if (-not $Silencioso) {
    Add-Type -AssemblyName System.Windows.Forms
    $r = [System.Windows.Forms.MessageBox]::Show(
        "Remover o $Nome deste computador?`n`nA pasta de backups e registro NÃO será apagada:`n$Dados",
        "Desinstalar $Nome", 'YesNo', 'Question')
    if ($r -ne 'Yes') { exit 0 }
}

# Fecha o programa, se estiver aberto
try {
    Invoke-WebRequest -Uri 'http://localhost:8765/api/sair' -Method Post -Body '{}' -ContentType 'application/json' `
        -Headers @{ 'X-Desunificador' = '1' } -UseBasicParsing -TimeoutSec 3 | Out-Null
} catch {}

$atalhos = @(
    (Join-Path ([Environment]::GetFolderPath('Desktop')) "$Nome.lnk"),
    (Join-Path ([Environment]::GetFolderPath('Programs')) $Nome)
)
foreach ($a in $atalhos) { if (Test-Path $a) { Remove-Item $a -Recurse -Force } }
$chave = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DesunificadorESUS'
if (Test-Path $chave) { Remove-Item $chave -Recurse -Force }

# Só apaga a pasta se for mesmo a do programa
Set-Location $env:TEMP
if ((Test-Path (Join-Path $Pasta 'desunificador.ps1')) -and (Test-Path (Join-Path $Pasta 'tela.html'))) {
    foreach ($a in 'desunificador.ps1', 'tela.html', 'desunificador.ico', 'README.md', 'TECNICO.md', 'LICENSE', 'versao.txt', 'desinstalar.ps1') {
        $f = Join-Path $Pasta $a; if (Test-Path $f) { Remove-Item $f -Force }
    }
    $b = Join-Path $Pasta 'backups'
    if ((Test-Path $b) -and -not (Get-ChildItem $b -Force)) { Remove-Item $b -Force }   # só se estiver vazia
    if (-not (Get-ChildItem $Pasta -Force)) { Remove-Item $Pasta -Force }
}

if (-not $Silencioso) {
    [System.Windows.Forms.MessageBox]::Show("$Nome removido.`n`nOs backups continuam em:`n$Dados", "Desinstalar $Nome", 'OK', 'Information') | Out-Null
}
