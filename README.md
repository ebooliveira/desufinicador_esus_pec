# Desunificador de cadastros · e-SUS APS PEC

Pequeno programa com tela no navegador para **separar cadastros de cidadão unificados por engano** no PEC do e-SUS APS (quando cadastros de pessoas diferentes foram juntados pela "Unificação de cadastros").

O PEC não oferece uma opção para desfazer uma unificação. Este programa faz a separação direto no banco, com simulação, verificações e backup.

## Como funciona

<p align="center">
  <a href="https://gitdiagram.com/ebooliveira/desufinicador_esus_pec"><img src="docs/diagrama.png" alt="Diagrama de arquitetura do Desunificador e-SUS: a tela no navegador conversa com um servidor local, que busca cidadãos, simula a separação e grava numa transação no PostgreSQL do PEC, com backup e registro" width="520"></a>
</p>
<p align="center"><sub>Diagrama gerado pelo <a href="https://gitdiagram.com/ebooliveira/desufinicador_esus_pec">GitDiagram</a> (clique para a versão interativa).</sub></p>

> ⚠️ **Use por sua conta e risco.** Ele altera o banco de dados do PEC diretamente. Teste sempre numa **cópia do banco** antes de usar em produção, faça backup completo (`pg_dump`) e rode fora do horário de atendimento. Testado no **PEC 5.6.5** (PostgreSQL 9.6); depois de atualizar o PEC, simule de novo antes de confiar.

## Requisitos

- Windows com PowerShell 5.1 (já vem no Windows 10/11)
- O `psql.exe` que acompanha a instalação do e-SUS (`C:\Program Files\e-SUS\database\current\bin\psql.exe`); se estiver em outro lugar, use `-Psql "caminho\psql.exe"`
- Nenhuma outra instalação é necessária

## Como instalar

1. Abra a página de [**Releases**](https://github.com/ebooliveira/desufinicador_esus_pec/releases/latest) e baixe **`Desunificador-e-SUS-<versão>-instalador.exe`**.
2. Dê dois cliques no arquivo, de preferência no computador onde o PEC está instalado (o programa usa o `psql` que vem com o e-SUS).
3. Se o Windows mostrar "O Windows protegeu o computador", clique em **Mais informações** e depois em **Executar assim mesmo**. O instalador não tem assinatura digital paga, por isso o aviso. O código está todo aqui no GitHub.
4. Pronto: o programa abre sozinho, e fica um atalho **Desunificador e-SUS** na Área de Trabalho e no Menu Iniciar.

O que o instalador faz:

- instala **só para o seu usuário**, sem pedir senha de administrador, em `%LOCALAPPDATA%\Programs\Desunificador e-SUS`;
- guarda backups e registro em **Documentos\Desunificador e-SUS** (no Menu Iniciar há o atalho "Backups e registro");
- registra o programa em **Configurações > Aplicativos instalados**, de onde dá para desinstalar. A desinstalação **não apaga** a pasta de backups.

Para atualizar, basta rodar o instalador da versão nova por cima.

**Sem instalador:** na mesma página de Releases há o `.zip` com os mesmos arquivos. Extraia e dê dois cliques em `instalar.cmd`. Também dá para baixar o código (botão **Code > Download ZIP**) e abrir direto pelo `Abrir Desunificador.bat`, sem instalar.

## Antes de usar no banco de produção

1. Faça um backup completo do banco (`pg_dump`) ou use uma **cópia** do banco para testar primeiro.
2. Na cópia, simule e grave um caso real e confira no PEC as abas **Unificações** e **Histórico** dos dois cidadãos.
3. Só então use em produção, fora do horário de atendimento.
4. Guarde a pasta `backups/` que o programa gera: ela permite desfazer uma separação (veja [TECNICO.md](TECNICO.md)).

## Como usar

1. Abra pelo atalho **Desunificador e-SUS** (ou, sem instalar, pelo `Abrir Desunificador.bat`). A tela abre no navegador em `http://localhost:8765/`. Se o programa já estiver aberto, o atalho só abre a tela de novo.
2. **Conectar:** informe servidor, porta, banco, usuário e senha do PostgreSQL do e-SUS. A senha fica só na memória do programa. Ao conectar, o programa faz uma **checagem de compatibilidade**: confere se existem todas as tabelas, colunas e a sequence de que depende, e mostra a versão do PEC detectada. Se faltar algo obrigatório, a gravação fica bloqueada.
3. **Buscar:** digite nome, CPF ou CNS de qualquer cadastro. Aparece o cadastro principal do grupo em que ele está.
4. **Escolher:** cada cadastro do grupo aparece num cartão, com o que difere do principal em vermelho e a etiqueta "parece outra pessoa" quando nome, mãe ou CPF não batem (há um atalho para marcar todos esses). Marque **"É de outra pessoa"** nos cadastros que pertencem a outra pessoa e escolha o **novo principal** (o programa sugere o que tem CPF e mais atendimentos). Um resumo mostra, em tempo real, quantos cadastros e atendimentos ficam em cada grupo.
5. **Simular:** mostra como os dois grupos ficariam. Nada é gravado. O painel **Detalhes técnicos** mostra:
   - o passo a passo, com quantas linhas cada comando altera em cada tabela;
   - os dados de outras tabelas que acompanham os prontuários separados (atendimentos, vacinas, odontologia etc.);
   - os dados que ficam presos aos cadastros (vínculo com equipe, núcleo familiar etc.);
   - um aviso sobre as tabelas de relatório (DW), com a consulta para verificar divergências;
   - os comandos SQL completos da transação.
6. **Gravar no banco:** só aparece depois de uma simulação com a mesma seleção, e pede confirmação.

Para fechar, clique em **Encerrar** na tela ou feche a janela do PowerShell.

Opções de linha de comando:

```powershell
.\desunificador.ps1 -Porta 8766 -Psql "D:\e-SUS\database\current\bin\psql.exe" -PastaDados "D:\Backups\Desunificador" -SemNavegador
```

## O que ele altera

Para os cadastros escolhidos (todos do mesmo grupo), numa única transação:

| Tabela | Alteração |
|---|---|
| `tb_cidadao_grupo` | os cadastros separados passam a apontar para o novo principal (`co_cidadao_master`, `co_cidadao_unificado`) |
| `tb_cidadao` | o novo principal fica ativo (`st_ativo`, `st_ativo_para_exibicao`); se o grupo antigo ficar só com o principal, ele deixa de ser marcado como unificado |
| `tb_prontuario` | os prontuários separados passam a ser agrupados no prontuário do novo principal (`co_prontuario_grupo`) |
| `tb_prontuario_grupo_historico` | remove os prontuários separados do agrupamento antigo |
| `tb_historico_unificacao` | se o novo grupo tiver mais de um cadastro, registra uma unificação (com a data e o profissional da unificação de referência escolhida), para a aba "Unificações" do PEC exibir os cadastros |

Os atendimentos não são movidos: eles continuam no prontuário do cadastro onde foram registrados, e passam a aparecer no grupo correto.

## Proteções

- **Simulação obrigatória:** a gravação só é liberada depois de simular a mesma seleção.
- **Transação única** com verificações antes (o principal está ativo, os cadastros ainda estão no grupo, o novo principal tem prontuário etc.) e depois (grupos e prontuários ficaram como esperado). Qualquer falha desfaz tudo.
- **Bloqueio das linhas** durante a operação (`lock_timeout` de 10 s) para não conflitar com o PEC.
- **Backup automático** em JSON das linhas afetadas, na pasta `backups/`, antes de gravar.
- **Log** de cada simulação/gravação em `desunificador.log`.
- O servidor só escuta em `localhost` e só aceita requisições da própria tela.

> A pasta `backups/` e o arquivo de log contêm dados de cidadãos. Eles estão no `.gitignore` e **não devem ser compartilhados**.

## O que ele não faz

- Não corrige dados pessoais de um cadastro que foi sobrescrito com dados de outra pessoa (nome, mãe, endereço). Isso deve ser corrigido pelo PEC ou por script específico.
- Não corrige o que já foi enviado ao Centralizador/SISAB. A Ficha de Cadastro Individual da pessoa separada deve ser refeita pelo ACS.
- Não move atendimentos entre prontuários.

## Informações técnicas

Detalhes de como o PEC unifica cadastros, tabelas envolvidas, integridade (chaves estrangeiras), tabelas de relatório e como desfazer uma separação: veja [TECNICO.md](TECNICO.md).

## Arquivos

- `desunificador.ps1`: servidor local e regras de banco
- `tela.html`: interface
- `Abrir Desunificador.bat`: abre sem instalar
- `instalar.ps1`, `instalar.cmd`, `desinstalar.ps1`: instalação e remoção
- `instalador.cs`, `empacotar.ps1`, `desunificador.ico`: geram o instalador `.exe` e o `.zip` do release (rode `empacotar.ps1`; usa só o que já vem no Windows)
- `TECNICO.md`: documentação técnica
- `LICENSE`: licença MIT
