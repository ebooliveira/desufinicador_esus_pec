# =====================================================================================
#  Instalador do Desunificador e-SUS PEC
#  Instala só para o usuário atual (não precisa de administrador):
#    programa  -> %LOCALAPPDATA%\Programs\Desunificador e-SUS
#    dados     -> Documentos\Desunificador e-SUS (backups e registro)
#  Cria atalhos na Área de Trabalho e no Menu Iniciar e registra em "Aplicativos instalados".
# =====================================================================================
param(
    [string]$Destino = '',
    [string]$PastaDados = '',
    [switch]$SemAtalhos,   # não cria atalhos nem registro no Windows (para testes)
    [switch]$SemAbrir,     # não abre o programa no fim
    [switch]$Silencioso    # não pergunta nada
)

$ErrorActionPreference = 'Stop'
$Versao = '1.0.0'
$Nome = 'Desunificador e-SUS'
$Origem = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $Destino)    { $Destino = Join-Path $env:LOCALAPPDATA "Programs\$Nome" }
if (-not $PastaDados) { $PastaDados = Join-Path ([Environment]::GetFolderPath('MyDocuments')) $Nome }

function Write-Passo([string]$t) { Write-Host "  - $t" }
function Exit-Instalador([int]$codigo) {
    if (-not $Silencioso) { try { Read-Host "`n  Pressione Enter para fechar" | Out-Null } catch {} }
    exit $codigo
}

try { $Host.UI.RawUI.WindowTitle = "Instalando $Nome $Versao" } catch {}
Write-Host ''
Write-Host "  Instalador do $Nome $Versao" -ForegroundColor Cyan
Write-Host '  Separa cadastros unificados por engano no e-SUS APS PEC.'
Write-Host ''

try {
    # 1. Arquivos do programa
    $arquivos = 'desunificador.ps1', 'tela.html', 'desinstalar.ps1', 'desunificador.ico', 'README.md', 'TECNICO.md', 'LICENSE'
    foreach ($a in $arquivos) {
        if (-not (Test-Path (Join-Path $Origem $a))) { throw "Arquivo do instalador não encontrado: $a. Baixe o instalador de novo." }
    }
    New-Item -ItemType Directory -Force $Destino | Out-Null
    New-Item -ItemType Directory -Force (Join-Path $PastaDados 'backups') | Out-Null
    foreach ($a in $arquivos) {
        Copy-Item (Join-Path $Origem $a) (Join-Path $Destino $a) -Force
        try { Unblock-File (Join-Path $Destino $a) } catch {}
    }
    Set-Content -Path (Join-Path $Destino 'versao.txt') -Value $Versao -Encoding ASCII
    Write-Passo "Programa copiado para: $Destino"
    Write-Passo "Backups e registro ficarão em: $PastaDados"

    # 2. Atalhos e registro no Windows
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argsPrograma = "-NoProfile -ExecutionPolicy Bypass -File `"$Destino\desunificador.ps1`" -PastaDados `"$PastaDados`""
    $argsDesinstalar = "-NoProfile -ExecutionPolicy Bypass -File `"$Destino\desinstalar.ps1`""
    $icone = Join-Path $Destino 'desunificador.ico'

    if (-not $SemAtalhos) {
        $wsh = New-Object -ComObject WScript.Shell
        function New-Atalho($caminho, $alvo, $argumentos, $descricao) {
            $l = $wsh.CreateShortcut($caminho)
            $l.TargetPath = $alvo
            if ($argumentos) { $l.Arguments = $argumentos }
            $l.WorkingDirectory = $Destino
            $l.IconLocation = "$icone,0"
            $l.Description = $descricao
            $l.Save()
        }
        $menu = Join-Path ([Environment]::GetFolderPath('Programs')) $Nome
        New-Item -ItemType Directory -Force $menu | Out-Null
        New-Atalho (Join-Path ([Environment]::GetFolderPath('Desktop')) "$Nome.lnk") $ps $argsPrograma 'Separar cadastros unificados por engano no e-SUS PEC'
        New-Atalho (Join-Path $menu "$Nome.lnk") $ps $argsPrograma 'Separar cadastros unificados por engano no e-SUS PEC'
        New-Atalho (Join-Path $menu 'Backups e registro.lnk') $PastaDados $null 'Pasta com os backups gerados antes de cada gravação'
        New-Atalho (Join-Path $menu "Desinstalar $Nome.lnk") $ps $argsDesinstalar "Remove o $Nome deste computador"
        Write-Passo 'Atalhos criados na Área de Trabalho e no Menu Iniciar'

        $chave = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DesunificadorESUS'
        New-Item -Path $chave -Force | Out-Null
        $valores = @{
            DisplayName = $Nome; DisplayVersion = $Versao; Publisher = 'Desunificador e-SUS (código aberto, licença MIT)'
            DisplayIcon = $icone; InstallLocation = $Destino; UninstallString = "`"$ps`" $argsDesinstalar"
            URLInfoAbout = 'https://github.com/ebooliveira/desufinicador_esus_pec'
        }
        foreach ($k in $valores.Keys) { Set-ItemProperty -Path $chave -Name $k -Value $valores[$k] }
        Set-ItemProperty -Path $chave -Name NoModify -Value 1 -Type DWord
        Set-ItemProperty -Path $chave -Name NoRepair -Value 1 -Type DWord
        Set-ItemProperty -Path $chave -Name EstimatedSize -Value 120 -Type DWord
        Write-Passo 'Registrado em "Aplicativos instalados" do Windows (para desinstalar)'
    }

    # 3. Confere se o e-SUS está neste computador
    $psql = @(Get-ChildItem -Path "$env:ProgramFiles\e-SUS\database\*\bin\psql.exe" -ErrorAction SilentlyContinue) + @(Get-Command psql -ErrorAction SilentlyContinue)
    Write-Host ''
    if ($psql | Where-Object { $_ }) {
        Write-Host '  e-SUS PEC encontrado neste computador.' -ForegroundColor Green
    } else {
        Write-Host '  Atenção: não encontrei o PEC (psql.exe) neste computador.' -ForegroundColor Yellow
        Write-Host '  O Desunificador usa o psql que vem com o e-SUS. Instale-o no servidor do PEC,' -ForegroundColor Yellow
        Write-Host '  ou num computador que tenha o PEC instalado.' -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host "  Pronto! $Nome $Versao instalado." -ForegroundColor Green
    if (-not $SemAtalhos) { Write-Host "  Para abrir depois: atalho ""$Nome"" na Área de Trabalho ou no Menu Iniciar." }
    Write-Host '  Lembre-se: teste primeiro numa cópia do banco e faça backup antes de gravar.' -ForegroundColor Gray
    Write-Host ''

    if (-not $SemAbrir) {
        Write-Passo 'Abrindo o programa...'
        Start-Process -FilePath $ps -ArgumentList $argsPrograma -WorkingDirectory $Destino
        Start-Sleep -Seconds 2
    } else {
        Exit-Instalador 0
    }
    exit 0
} catch {
    Write-Host ''
    Write-Host "  A instalação não foi concluída: $($_.Exception.Message)" -ForegroundColor Red
    Exit-Instalador 1
}
