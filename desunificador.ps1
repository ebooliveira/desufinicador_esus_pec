# =====================================================================================
#  Desunificador e-SUS PEC
#  Pequeno servidor local (só responde em localhost) com tela no navegador para
#  separar cadastros unificados por engano. Usa o psql que vem com o e-SUS.
#  Testado com PEC 5.6.5 / PostgreSQL 9.6.
# =====================================================================================
param(
    [int]$Porta = 8765,
    [string]$Psql = '',
    [string]$PastaDados = '',
    [switch]$SemNavegador
)

$Versao = '1.0.0'
$ErrorActionPreference = 'Stop'
$Pasta = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $PastaDados) { $PastaDados = $Pasta }
$PastaBackup = Join-Path $PastaDados 'backups'
$ArquivoLog = Join-Path $PastaDados 'desunificador.log'
New-Item -ItemType Directory -Force $PastaBackup | Out-Null

function Stop-ComErro([string]$texto) {
    Write-Host ''
    Write-Host "  $texto" -ForegroundColor Red
    Write-Host ''
    # Aberto por atalho: segura a janela para a pessoa conseguir ler a mensagem.
    if (-not $SemNavegador) { try { Read-Host '  Pressione Enter para fechar' | Out-Null } catch {} }
    exit 1
}

# ---------- Localiza o psql ----------
if (-not $Psql) {
    $candidatos = @('C:\Program Files\e-SUS\database\current\bin\psql.exe')
    foreach ($raiz in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, 'D:\Program Files', 'C:', 'D:')) {
        if ($raiz -and (Test-Path -LiteralPath "$raiz\")) {
            try { $candidatos += @(Get-ChildItem -Path "$raiz\e-SUS\database\*\bin\psql.exe" -ErrorAction SilentlyContinue | ForEach-Object FullName) } catch {}
        }
    }
    $Psql = $candidatos | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if (-not $Psql) { $c = Get-Command psql -ErrorAction SilentlyContinue; if ($c) { $Psql = $c.Source } }
}
if (-not $Psql -or -not (Test-Path $Psql)) {
    Stop-ComErro ('Não encontrei o psql.exe (ele vem com a instalação do e-SUS PEC, na pasta e-SUS\database\...\bin).' +
        "`n  Este computador precisa ter o PEC instalado, ou informe o caminho:`n  .\desunificador.ps1 -Psql ""C:\caminho\psql.exe""")
}

$script:Conexao = $null   # host, porta, banco, usuario, senha (só em memória)

# ---------- Utilitários ----------
function Write-Log([string]$msg) {
    $linha = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $msg
    Add-Content -Path $ArquivoLog -Value $linha -Encoding UTF8
    Write-Host $linha
}

function ConvertTo-SqlLiteral([string]$s) {
    if ($null -eq $s) { return 'NULL' }
    $s = $s -replace "`0", ''
    return "'" + ($s -replace "'", "''") + "'"
}

function ConvertTo-SemAcento([string]$s) {
    $n = $s.Normalize([Text.NormalizationForm]::FormD)
    $sb = New-Object Text.StringBuilder
    foreach ($ch in $n.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($ch) }
    }
    return $sb.ToString().ToLowerInvariant()
}

function Invoke-Psql([string]$sql) {
    if (-not $script:Conexao) { throw 'Não conectado ao banco.' }
    $c = $script:Conexao
    $tmp = [IO.Path]::GetTempFileName()
    [IO.File]::WriteAllText($tmp, "\set ON_ERROR_STOP on`n" + $sql, (New-Object Text.UTF8Encoding $false))
    try {
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $Psql
        $psi.Arguments = ('-X -q -A -t -h "{0}" -p {1} -U "{2}" -d "{3}" -f "{4}"' -f $c.host, $c.porta, $c.usuario, $c.banco, $tmp)
        $psi.EnvironmentVariables['PGPASSWORD'] = $c.senha
        $psi.EnvironmentVariables['PGCLIENTENCODING'] = 'UTF8'
        $psi.EnvironmentVariables['PGCONNECT_TIMEOUT'] = '10'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
        $proc = [Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        $out = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()
        $err = $errTask.Result
        # O JSON pode vir quebrado em várias linhas: pega tudo depois do marcador RESULT:
        $resultado = $null
        $pos = $out.LastIndexOf('RESULT:')
        if ($pos -ge 0) { $resultado = $out.Substring($pos + 7).Trim() }
        $erro = ($err -split "`r?`n" | Where-Object { $_ -match '(ERROR|ERRO|FATAL):' } | ForEach-Object { ($_ -replace '^.*?(ERROR|ERRO|FATAL):\s*', '') }) -join ' '
        $avisos = @($err -split "`r?`n" | Where-Object { $_ -match '(NOTICE|AVISO):' } | ForEach-Object { ($_ -replace '^.*?(NOTICE|AVISO):\s*', '') })
        if ($proc.ExitCode -ne 0 -and -not $erro) { $erro = ($err.Trim() -replace '^psql:\s*', '') }
        if ($proc.ExitCode -ne 0 -and -not $erro) { $erro = "psql terminou com código $($proc.ExitCode)." }
        return [pscustomobject]@{ ok = ($proc.ExitCode -eq 0); json = $resultado; erro = $erro; avisos = $avisos; bruto = $err }
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
}

function Get-IdLista($valor) {
    $ids = @()
    foreach ($v in @($valor)) { $ids += [long]$v }
    if ($ids.Count -eq 0) { throw 'Nenhum cadastro selecionado.' }
    return $ids
}

# ---------- Consultas ----------
function Invoke-Buscar([string]$termo) {
    $termo = ($termo + '').Trim()
    if ($termo.Length -lt 3) { throw 'Digite ao menos 3 caracteres.' }
    if ($termo.Length -gt 100) { $termo = $termo.Substring(0, 100) }
    $digitos = $termo -replace '\D', ''
    if ($digitos.Length -ge 11 -and $digitos.Length -eq ($termo -replace '[\s\.\-/]', '').Length) {
        $cond = "(c.nu_cpf = $(ConvertTo-SqlLiteral $digitos) OR c.nu_cns = $(ConvertTo-SqlLiteral $digitos))"
    } else {
        $nome = ConvertTo-SemAcento $termo
        $nome = ($nome -replace '[\\%_]', '') -replace '\s+', ' '
        $cond = "c.no_cidadao_filtro LIKE $(ConvertTo-SqlLiteral ('%' + $nome + '%'))"
    }
    $sql = @"
WITH achados AS (
  SELECT DISTINCT g.co_cidadao_master AS id
    FROM tb_cidadao c JOIN tb_cidadao_grupo g ON g.co_cidadao = c.co_seq_cidadao
   WHERE $cond
   LIMIT 300)
SELECT 'RESULT:' || coalesce(json_agg(t ORDER BY t.membros DESC, t.nome), '[]')
  FROM (SELECT c.co_seq_cidadao AS id, c.no_cidadao AS nome, c.nu_cpf AS cpf, c.nu_cns AS cns,
               to_char(c.dt_nascimento, 'DD/MM/YYYY') AS nasc, c.no_mae AS mae, c.st_ativo AS ativo,
               (SELECT count(*) FROM tb_cidadao_grupo g2 WHERE g2.co_cidadao_master = c.co_seq_cidadao) AS membros
          FROM tb_cidadao c JOIN achados a ON a.id = c.co_seq_cidadao
         LIMIT 50) t;
"@
    return Invoke-Psql $sql
}

function Get-SqlGrupo([string]$masterExpr) {
    # Devolve um json_build_object com principal, membros e histórico de unificações do grupo
    return @"
json_build_object(
  'principal', $masterExpr,
  'membros', (SELECT coalesce(json_agg(t ORDER BY t.principal DESC, t.id), '[]') FROM (
      SELECT c.co_seq_cidadao AS id, (c.co_seq_cidadao = g.co_cidadao_master) AS principal,
             c.no_cidadao AS nome, c.nu_cpf AS cpf, c.nu_cns AS cns,
             to_char(c.dt_nascimento, 'DD/MM/YYYY') AS nasc, c.no_mae AS mae, c.st_ativo AS ativo,
             to_char(c.dt_atualizado, 'DD/MM/YYYY') AS atualizado,
             pr.co_seq_prontuario AS prontuario,
             (SELECT count(*) FROM tb_atend a WHERE a.co_prontuario = pr.co_seq_prontuario) AS atendimentos,
             (SELECT to_char(min(a.dt_inicio), 'DD/MM/YYYY') FROM tb_atend a WHERE a.co_prontuario = pr.co_seq_prontuario) AS primeiro,
             (SELECT to_char(max(a.dt_inicio), 'DD/MM/YYYY') FROM tb_atend a WHERE a.co_prontuario = pr.co_seq_prontuario) AS ultimo
        FROM tb_cidadao_grupo g
        JOIN tb_cidadao c ON c.co_seq_cidadao = g.co_cidadao
        LEFT JOIN tb_prontuario pr ON pr.co_cidadao = c.co_seq_cidadao
       WHERE g.co_cidadao_master = $masterExpr) t),
  'unificacoes', (SELECT coalesce(json_agg(u ORDER BY u.data_iso), '[]') FROM (
      SELECT h.co_seq_historico_unificacao AS id, to_char(h.dt_unificacao, 'DD/MM/YYYY HH24:MI') AS data,
             h.dt_unificacao AS data_iso, g.co_cidadao AS cadastro,
             coalesce(nullif(p.no_social_profissional, ''), p.no_civil_profissional) AS profissional
        FROM tb_historico_unificacao h
        JOIN tb_cidadao_grupo g ON g.co_seq_cidadao_grupo = h.co_cidadao_grupo
        LEFT JOIN tb_prof p ON p.co_seq_prof = h.co_prof
       WHERE g.co_cidadao IN (SELECT co_cidadao FROM tb_cidadao_grupo WHERE co_cidadao_master = $masterExpr)) u)
)
"@
}

function Get-Grupo([long]$master) {
    $sql = "SELECT 'RESULT:' || $(Get-SqlGrupo ([string]$master))::text;"
    return Invoke-Psql $sql
}

# ---------- Compatibilidade do banco ----------
# Tudo de que o programa depende. Se faltar algo obrigatório, a gravação é bloqueada.
$script:Compativel = $false
$SqlCompatibilidade = @'
WITH req(tabela, coluna, obrigatorio, uso) AS (VALUES
  ('tb_cidadao','co_seq_cidadao',true,'identificação do cadastro'),
  ('tb_cidadao','no_cidadao',true,'exibição'),
  ('tb_cidadao','no_cidadao_filtro',true,'busca por nome'),
  ('tb_cidadao','nu_cpf',true,'busca e exibição'),
  ('tb_cidadao','nu_cns',true,'busca e exibição'),
  ('tb_cidadao','no_mae',true,'exibição'),
  ('tb_cidadao','dt_nascimento',true,'exibição'),
  ('tb_cidadao','st_ativo',true,'ativar o novo principal'),
  ('tb_cidadao','st_unificado',true,'marcar unificação'),
  ('tb_cidadao','st_ativo_para_exibicao',true,'exibir o novo principal no PEC'),
  ('tb_cidadao','dt_atualizado',true,'exibição'),
  ('tb_cidadao_grupo','co_seq_cidadao_grupo',true,'grupo do cadastro'),
  ('tb_cidadao_grupo','co_cidadao',true,'grupo do cadastro'),
  ('tb_cidadao_grupo','co_cidadao_master',true,'principal do grupo'),
  ('tb_cidadao_grupo','co_cidadao_unificado',true,'aba Unificações'),
  ('tb_cidadao_grupo','dt_atualizacao',true,'data da alteração'),
  ('tb_prontuario','co_seq_prontuario',true,'prontuário do cadastro'),
  ('tb_prontuario','co_cidadao',true,'prontuário do cadastro'),
  ('tb_prontuario','co_prontuario_grupo',true,'agrupamento de prontuários'),
  ('tb_prontuario_grupo_historico','co_prontuario_grupo',true,'histórico de agrupamento'),
  ('tb_prontuario_grupo_historico','co_prontuario',true,'histórico de agrupamento'),
  ('tb_historico_unificacao','co_seq_historico_unificacao',true,'aba Unificações'),
  ('tb_historico_unificacao','dt_unificacao',true,'aba Unificações'),
  ('tb_historico_unificacao','co_cidadao_grupo',true,'aba Unificações'),
  ('tb_historico_unificacao','co_prof',true,'aba Unificações'),
  ('tb_atend','co_prontuario',true,'contagem de atendimentos'),
  ('tb_atend','dt_inicio',true,'período dos atendimentos'),
  ('tb_prof','co_seq_prof',true,'nome do profissional'),
  ('tb_prof','no_civil_profissional',true,'nome do profissional'),
  ('tb_prof','no_social_profissional',true,'nome social do profissional'),
  ('tb_dim_cidadao_pec_grupo','co_cidadao_master',false,'aviso sobre relatórios (DW)')
),
itens AS (
  SELECT r.tabela || '.' || r.coluna AS item, r.obrigatorio, r.uso,
         EXISTS (SELECT 1 FROM information_schema.columns c
                  WHERE c.table_schema = 'public' AND c.table_name = r.tabela AND c.column_name = r.coluna) AS ok
    FROM req r
  UNION ALL
  SELECT 'sequence sq_histunif_cosqhistunif', true, 'novo registro na aba Unificações',
         EXISTS (SELECT 1 FROM pg_class WHERE relkind = 'S' AND relname = 'sq_histunif_cosqhistunif')
)
SELECT 'RESULT:' || json_build_object(
  'banco', current_database(),
  'versao', version(),
  'versaoPec', CASE WHEN to_regclass('tb_envio_rnds') IS NOT NULL
                    THEN (SELECT nu_versao_pec FROM tb_envio_rnds WHERE nu_versao_pec IS NOT NULL ORDER BY co_seq_envio_rnds DESC LIMIT 1) END,
  'versaoTestada', '5.6.5',
  'compativel', NOT EXISTS (SELECT 1 FROM itens WHERE obrigatorio AND NOT ok),
  'itens', (SELECT json_agg(i ORDER BY i.ok, i.item) FROM itens i)
)::text;
'@

# ---------- Desunificação ----------
function Invoke-Desunificar($req) {
    $O = [long]$req.principalAtual
    $mov = Get-IdLista $req.separar
    $m = [long]$req.novoPrincipal
    $histRef = $null
    if ($req.unificacaoReferencia) { $histRef = [long]$req.unificacaoReferencia }
    $aplicar = ($req.aplicar -eq $true)
    $n = $mov.Count
    $arr = 'ARRAY[' + ($mov -join ',') + ']::bigint[]'

    if ($mov -contains $O) { throw 'O cadastro principal atual não pode ser separado. Escolha os outros cadastros.' }
    if ($mov -notcontains $m) { throw 'O novo principal precisa estar entre os cadastros separados.' }
    if ($n -gt 1 -and -not $histRef) { throw 'Escolha a unificação de referência para registrar o histórico do novo grupo.' }

    if (-not $script:Compativel) { throw 'Este banco não passou na checagem de compatibilidade. Veja os itens faltando no passo 1.' }

    # Passo 6: histórico de unificação do novo grupo (só se tiver mais de um cadastro)
    if ($n -gt 1) {
        $histSql = @"
  INSERT INTO tb_historico_unificacao (co_seq_historico_unificacao, dt_unificacao, co_cidadao_grupo, co_prof)
  SELECT nextval('sq_histunif_cosqhistunif'), h.dt_unificacao,
         (SELECT co_seq_cidadao_grupo FROM tb_cidadao_grupo WHERE co_cidadao = $m), h.co_prof
    FROM tb_historico_unificacao h
   WHERE h.co_seq_historico_unificacao = $histRef
     AND NOT EXISTS (SELECT 1 FROM tb_historico_unificacao x
                      WHERE x.co_cidadao_grupo = (SELECT co_seq_cidadao_grupo FROM tb_cidadao_grupo WHERE co_cidadao = $m));
  GET DIAGNOSTICS qtd = ROW_COUNT;
  INSERT INTO _passos VALUES (6, 'tb_historico_unificacao', 'INSERT', qtd,
    'Registra a unificação do novo grupo (data e profissional da unificação de referência) para a aba Unificações do PEC exibir os cadastros. 0 = já existia.');
"@
    } else {
        $histSql = "  INSERT INTO _passos VALUES (6, 'tb_historico_unificacao', '-', 0, 'Não se aplica: o novo grupo tem um só cadastro.');"
    }

    # Análise de impacto: o que existe em outras tabelas ligado aos cadastros/prontuários separados
    $sqlImpacto = @"
CREATE TEMP TABLE _passos (ordem int, tabela text, operacao text, linhas int, descricao text) ON COMMIT DROP;
CREATE TEMP TABLE _impacto (tipo text, tabela text, coluna text, linhas bigint) ON COMMIT DROP;

DO `$`$
DECLARE r record; qtd bigint;
BEGIN
  -- Dados presos ao prontuário: acompanham os prontuários separados sem precisar mudar
  FOR r IN SELECT DISTINCT c.conrelid::regclass::text AS t, a.attname::text AS col
             FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
            WHERE c.contype = 'f' AND c.confrelid = 'tb_prontuario'::regclass
              AND c.conrelid <> 'tb_prontuario_grupo_historico'::regclass LOOP
    EXECUTE format('SELECT count(*) FROM %s WHERE %I IN (SELECT co_seq_prontuario FROM tb_prontuario WHERE co_cidadao = ANY(%s))', r.t, r.col, '$arr') INTO qtd;
    IF qtd > 0 THEN INSERT INTO _impacto VALUES ('prontuario', r.t, r.col, qtd); END IF;
  END LOOP;
  -- Dados presos ao cadastro: continuam nos mesmos cadastros
  FOR r IN SELECT DISTINCT c.conrelid::regclass::text AS t, a.attname::text AS col
             FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
            WHERE c.contype = 'f' AND c.confrelid = 'tb_cidadao'::regclass
              AND c.conrelid NOT IN ('tb_cidadao_grupo'::regclass, 'tb_prontuario'::regclass) LOOP
    EXECUTE format('SELECT count(*) FROM %s WHERE %I = ANY(%s)', r.t, r.col, '$arr') INTO qtd;
    IF qtd > 0 THEN INSERT INTO _impacto VALUES ('cadastro', r.t, r.col, qtd); END IF;
  END LOOP;
  -- Tabela de relatório (DW): não é alterada; fica divergente até o PEC reprocessar
  IF to_regclass('tb_dim_cidadao_pec_grupo') IS NOT NULL THEN
    EXECUTE format('SELECT count(*) FROM tb_dim_cidadao_pec_grupo WHERE co_cidadao = ANY(%s)', '$arr') INTO qtd;
    INSERT INTO _impacto VALUES ('relatorio', 'tb_dim_cidadao_pec_grupo', 'co_cidadao_master', qtd);
  END IF;
END `$`$;
"@

    # Operações, cada uma registrando quantas linhas alterou
    $sqlOps = @"
DO `$`$
DECLARE qtd int;
BEGIN
  UPDATE tb_cidadao_grupo
     SET co_cidadao_master = $m, co_cidadao_unificado = $m, dt_atualizacao = now()
   WHERE co_cidadao = ANY($arr);
  GET DIAGNOSTICS qtd = ROW_COUNT;
  INSERT INTO _passos VALUES (1, 'tb_cidadao_grupo', 'UPDATE', qtd,
    'Os cadastros separados passam a apontar para o novo principal $m (co_cidadao_master, co_cidadao_unificado).');

  UPDATE tb_cidadao SET st_ativo = 1, st_ativo_para_exibicao = 1,
         st_unificado = CASE WHEN $n > 1 THEN 1 ELSE 0 END
   WHERE co_seq_cidadao = $m;
  GET DIAGNOSTICS qtd = ROW_COUNT;
  INSERT INTO _passos VALUES (2, 'tb_cidadao', 'UPDATE', qtd,
    'O novo principal $m fica ativo e visível no PEC (st_ativo, st_ativo_para_exibicao, st_unificado).');

  UPDATE tb_cidadao SET st_unificado = 0
   WHERE co_seq_cidadao = $O AND (SELECT count(*) FROM tb_cidadao_grupo WHERE co_cidadao_master = $O) = 1;
  GET DIAGNOSTICS qtd = ROW_COUNT;
  INSERT INTO _passos VALUES (3, 'tb_cidadao', 'UPDATE', qtd,
    'O principal antigo $O deixa de ser marcado como unificado, só se ficou sozinho no grupo (0 = continua com outros cadastros).');

  DELETE FROM tb_prontuario_grupo_historico
   WHERE co_prontuario_grupo = (SELECT co_seq_prontuario FROM tb_prontuario WHERE co_cidadao = $O)
     AND co_prontuario IN (SELECT co_seq_prontuario FROM tb_prontuario WHERE co_cidadao = ANY($arr));
  GET DIAGNOSTICS qtd = ROW_COUNT;
  INSERT INTO _passos VALUES (4, 'tb_prontuario_grupo_historico', 'DELETE', qtd,
    'Remove os prontuários separados do histórico de agrupamento do principal antigo.');

  UPDATE tb_prontuario
     SET co_prontuario_grupo = (SELECT co_seq_prontuario FROM tb_prontuario WHERE co_cidadao = $m)
   WHERE co_cidadao = ANY($arr);
  GET DIAGNOSTICS qtd = ROW_COUNT;
  INSERT INTO _passos VALUES (5, 'tb_prontuario', 'UPDATE', qtd,
    'Os prontuários separados passam a ser agrupados no prontuário do novo principal (co_prontuario_grupo). Atendimentos e demais registros clínicos vão junto.');

$histSql
END `$`$;
"@

    $sql = @"
BEGIN;
SET LOCAL lock_timeout = '10s';

DO `$`$
DECLARE v int;
BEGIN
  PERFORM 1 FROM tb_cidadao_grupo WHERE co_cidadao_master = $O FOR UPDATE;
  PERFORM 1 FROM tb_cidadao WHERE co_seq_cidadao IN ($O, $m) FOR UPDATE;

  IF NOT EXISTS (SELECT 1 FROM tb_cidadao WHERE co_seq_cidadao = $O AND st_ativo = 1) THEN
    RAISE EXCEPTION 'O cadastro principal % não está ativo. Recarregue a tela.', $O; END IF;
  IF NOT EXISTS (SELECT 1 FROM tb_cidadao_grupo WHERE co_cidadao = $O AND co_cidadao_master = $O) THEN
    RAISE EXCEPTION 'O cadastro % não é mais o principal do grupo. Recarregue a tela.', $O; END IF;

  SELECT count(*) INTO v FROM tb_cidadao_grupo WHERE co_cidadao = ANY($arr) AND co_cidadao_master = $O;
  IF v <> $n THEN
    RAISE EXCEPTION 'Algum cadastro selecionado não está mais no grupo %. Recarregue a tela.', $O; END IF;

  IF EXISTS (SELECT 1 FROM tb_prontuario WHERE co_cidadao = ANY($arr))
     AND NOT EXISTS (SELECT 1 FROM tb_prontuario WHERE co_cidadao = $m) THEN
    RAISE EXCEPTION 'O novo principal (%) não tem prontuário. Escolha outro cadastro como principal.', $m; END IF;

  IF $(if ($histRef) { $histRef } else { 'NULL' }) IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM tb_historico_unificacao h JOIN tb_cidadao_grupo g ON g.co_seq_cidadao_grupo = h.co_cidadao_grupo
        WHERE h.co_seq_historico_unificacao = $(if ($histRef) { $histRef } else { 'NULL' })
          AND g.co_cidadao IN (SELECT co_cidadao FROM tb_cidadao_grupo WHERE co_cidadao_master = $O)) THEN
    RAISE EXCEPTION 'A unificação de referência não pertence a este grupo.'; END IF;
END `$`$;

-- Análise de impacto (somente leitura)
$sqlImpacto

-- Operações
$sqlOps

-- Pós-verificações
DO `$`$
DECLARE v int;
BEGIN
  SELECT count(*) INTO v FROM tb_cidadao_grupo WHERE co_cidadao_master = $m;
  IF v <> $n THEN RAISE EXCEPTION 'Falha: o novo grupo ficou com % cadastros, esperado $n.', v; END IF;
  IF EXISTS (SELECT 1 FROM tb_cidadao_grupo WHERE co_cidadao_master = $O AND co_cidadao = ANY($arr)) THEN
    RAISE EXCEPTION 'Falha: ainda há cadastro separado no grupo antigo.'; END IF;
  SELECT count(*) INTO v FROM tb_cidadao WHERE co_seq_cidadao IN ($O, $m) AND st_ativo = 1;
  IF v <> 2 THEN RAISE EXCEPTION 'Falha: os dois principais não ficaram ativos.'; END IF;
  IF EXISTS (SELECT 1 FROM tb_prontuario WHERE co_cidadao = ANY($arr)
              AND co_prontuario_grupo IS DISTINCT FROM (SELECT co_seq_prontuario FROM tb_prontuario WHERE co_cidadao = $m)) THEN
    RAISE EXCEPTION 'Falha: prontuário separado ainda aponta para o grupo antigo.'; END IF;
  RAISE NOTICE 'Verificações OK';
END `$`$;

SELECT 'RESULT:' || json_build_object(
  'grupoAntigo', $(Get-SqlGrupo ([string]$O)),
  'grupoNovo',   $(Get-SqlGrupo ([string]$m)),
  'passos',  (SELECT json_agg(p ORDER BY p.ordem) FROM _passos p),
  'impacto', (SELECT coalesce(json_agg(i ORDER BY i.tipo, i.linhas DESC), '[]') FROM _impacto i))::text;

$(if ($aplicar) { 'COMMIT;' } else { 'ROLLBACK;' })
"@

    $arquivoBackup = $null
    if ($aplicar) {
        # Backup das linhas que podem mudar, antes da transação
        $ids = (@($O, $m) + $mov | Select-Object -Unique) -join ','
        $sqlBkp = @"
SELECT 'RESULT:' || json_build_object(
  'gerado_em', now(),
  'principal_atual', $O, 'novo_principal', $m, 'separados', $arr,
  'tb_cidadao', (SELECT json_agg(t) FROM tb_cidadao t WHERE co_seq_cidadao IN ($ids)),
  'tb_cidadao_grupo', (SELECT json_agg(t) FROM tb_cidadao_grupo t WHERE co_cidadao_master = $O OR co_cidadao IN ($ids)),
  'tb_prontuario', (SELECT json_agg(t) FROM tb_prontuario t WHERE co_cidadao IN (SELECT co_cidadao FROM tb_cidadao_grupo WHERE co_cidadao_master = $O)),
  'tb_prontuario_grupo_historico', (SELECT json_agg(t) FROM tb_prontuario_grupo_historico t
        WHERE co_prontuario_grupo IN (SELECT co_seq_prontuario FROM tb_prontuario WHERE co_cidadao IN ($O, $m))),
  'tb_historico_unificacao', (SELECT json_agg(t) FROM tb_historico_unificacao t
        WHERE co_cidadao_grupo IN (SELECT co_seq_cidadao_grupo FROM tb_cidadao_grupo WHERE co_cidadao_master = $O))
)::text;
"@
        $bkp = Invoke-Psql $sqlBkp
        if (-not $bkp.ok -or -not $bkp.json) { throw "Não consegui gerar o backup, nada foi alterado. $($bkp.erro)" }
        $arquivoBackup = Join-Path $PastaBackup ('desunificacao_{0:yyyyMMdd_HHmmss}_{1}_para_{2}.json' -f (Get-Date), $O, $m)
        [IO.File]::WriteAllText($arquivoBackup, $bkp.json, (New-Object Text.UTF8Encoding $false))
    }

    $r = Invoke-Psql $sql
    $modo = if ($aplicar) { 'APLICADO' } else { 'SIMULADO' }
    if ($r.ok) {
        Write-Log ("{0}: grupo {1} -> cadastros [{2}] separados com principal {3}{4}" -f $modo, $O, ($mov -join ','), $m, $(if ($arquivoBackup) { " (backup: $(Split-Path -Leaf $arquivoBackup))" } else { '' }))
    } else {
        Write-Log ("FALHOU ({0}): grupo {1} -> [{2}]: {3}" -f $modo, $O, ($mov -join ','), $r.erro)
    }
    $r | Add-Member -NotePropertyName backup -NotePropertyValue $(if ($arquivoBackup) { Split-Path -Leaf $arquivoBackup } else { $null })
    $r | Add-Member -NotePropertyName aplicado -NotePropertyValue ($aplicar -and $r.ok)
    $r | Add-Member -NotePropertyName sql -NotePropertyValue $sql
    return $r
}

# ---------- Servidor HTTP ----------
function Send-Resposta($ctx, [int]$status, [string]$tipo, [string]$corpo) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($corpo)
    $ctx.Response.StatusCode = $status
    $ctx.Response.ContentType = $tipo
    $ctx.Response.Headers['Cache-Control'] = 'no-store'
    $ctx.Response.ContentLength64 = $bytes.Length
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.OutputStream.Close()
}

function Send-Json($ctx, $obj) {
    Send-Resposta $ctx 200 'application/json; charset=utf-8' ($obj | ConvertTo-Json -Depth 6 -Compress)
}

function Send-ResultadoPsql($ctx, $r) {
    # Monta o JSON à mão para não reprocessar o JSON que veio do banco
    $dados = if ($r.json) { $r.json } else { 'null' }
    $extra = @{ ok = $r.ok; erro = $r.erro; avisos = $r.avisos }
    if ($r.PSObject.Properties['backup']) { $extra.backup = $r.backup; $extra.aplicado = $r.aplicado }
    if ($r.PSObject.Properties['sql']) { $extra.sql = $r.sql }
    $base = ($extra | ConvertTo-Json -Depth 4 -Compress)
    $corpo = $base.Substring(0, $base.Length - 1) + ',"dados":' + $dados + '}'
    Send-Resposta $ctx 200 'application/json; charset=utf-8' $corpo
}

$listener = New-Object Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Porta/")
$url = "http://localhost:$Porta/"
try { $listener.Start() } catch {
    # Se o Desunificador já está aberto, só abre a tela de novo.
    $jaAberto = $false
    try { $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 3; $jaAberto = $r.Content -match 'Desunificador' } catch {}
    if ($jaAberto) {
        Write-Host "  O Desunificador já está aberto. Abrindo a tela em $url" -ForegroundColor Yellow
        if (-not $SemNavegador) { try { Start-Process $url } catch {} }
        exit 0
    }
    Stop-ComErro "Não consegui abrir a porta $Porta (outro programa está usando). Tente: .\desunificador.ps1 -Porta 8766"
}
Write-Host ''
Write-Host "  Desunificador e-SUS $Versao rodando em $url" -ForegroundColor Green
Write-Host "  Backups e registro: $PastaDados" -ForegroundColor Gray
Write-Host '  Feche esta janela (ou clique em "Encerrar" na tela) para parar.' -ForegroundColor Gray
Write-Host ''
if (-not $SemNavegador) { try { Start-Process $url } catch {} }

$html = [IO.File]::ReadAllText((Join-Path $Pasta 'tela.html'), [Text.Encoding]::UTF8)
$rodando = $true
while ($rodando -and $listener.IsListening) {
    $ctx = $listener.GetContext()
    try {
        $caminho = $ctx.Request.Url.AbsolutePath
        if ($ctx.Request.HttpMethod -eq 'GET' -and $caminho -eq '/') {
            Send-Resposta $ctx 200 'text/html; charset=utf-8' $html
            continue
        }
        if ($ctx.Request.HttpMethod -ne 'POST') { Send-Resposta $ctx 404 'text/plain' 'Não encontrado'; continue }
        # Só aceita chamadas vindas da própria tela
        if ($ctx.Request.Headers['X-Desunificador'] -ne '1') { Send-Resposta $ctx 403 'text/plain' 'Proibido'; continue }

        $leitor = New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)
        $corpo = $leitor.ReadToEnd()
        $req = if ($corpo) { $corpo | ConvertFrom-Json } else { $null }

        switch ($caminho) {
            '/api/conectar' {
                $h = [string]$req.host; $u = [string]$req.usuario; $b = [string]$req.banco
                foreach ($v in @($h, $u, $b)) { if ($v -notmatch '^[\w\.\-]+$') { throw 'Servidor, banco ou usuário com caracteres inválidos.' } }
                $script:Conexao = @{ host = $h; porta = [int]$req.porta; banco = $b; usuario = $u; senha = [string]$req.senha }
                $script:Compativel = $false
                $r = Invoke-Psql $SqlCompatibilidade
                if (-not $r.ok) { $script:Conexao = $null }
                else {
                    $script:Compativel = (($r.json | ConvertFrom-Json).compativel -eq $true)
                    Write-Log "Conectado em $h`:$($req.porta)/$b como $u (compatível: $($script:Compativel))"
                }
                Send-ResultadoPsql $ctx $r
            }
            '/api/buscar'      { Send-ResultadoPsql $ctx (Invoke-Buscar ([string]$req.termo)) }
            '/api/grupo'       { Send-ResultadoPsql $ctx (Get-Grupo ([long]$req.principal)) }
            '/api/desunificar' { Send-ResultadoPsql $ctx (Invoke-Desunificar $req) }
            '/api/sair' {
                Send-Json $ctx @{ ok = $true }
                $rodando = $false
            }
            default { Send-Resposta $ctx 404 'text/plain' 'Não encontrado' }
        }
    } catch {
        try { Send-Json $ctx @{ ok = $false; erro = $_.Exception.Message } } catch {}
    }
}
$listener.Stop()
Write-Host 'Desunificador encerrado.'
