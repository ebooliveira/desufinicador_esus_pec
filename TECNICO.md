# Informações técnicas

Como a unificação de cadastros funciona no banco do PEC, o que o Desunificador altera e o que pode ser afetado. Levantamento feito no **PEC 5.6.5 / PostgreSQL 9.6**; outras versões podem ter estrutura diferente.

## 1. Como o PEC unifica cadastros

Ao unificar, o PEC **não apaga nem mescla** os cadastros. Ele:

1. Cria um **novo cadastro principal** em `tb_cidadao`, com uma nova Ficha de Cadastro Individual (`tb_cds_cad_individual` + respostas) e um **novo prontuário** em `tb_prontuario`.
2. Marca os cadastros antigos como inativos (`st_ativo = 0`, `st_ativo_para_exibicao = 0`, `st_unificado = 1`).
3. Aponta todos os cadastros para o principal em `tb_cidadao_grupo` (`co_cidadao_master`).
4. Agrupa os prontuários antigos no prontuário do principal (`tb_prontuario.co_prontuario_grupo`) e registra isso em `tb_prontuario_grupo_historico`.
5. Registra a operação em `tb_historico_unificacao` (data e profissional).

Unificações sucessivas encadeiam esse processo: cada nova unificação cria outro cadastro principal e reaponta o grupo inteiro para ele.

### Tabelas centrais

| Tabela | Papel | Colunas relevantes |
|---|---|---|
| `tb_cidadao` | um registro por cadastro | `co_seq_cidadao`, `st_ativo`, `st_unificado`, `st_ativo_para_exibicao` |
| `tb_cidadao_grupo` | um registro por cadastro, diz a qual grupo pertence | `co_seq_cidadao_grupo`, `co_cidadao`, `co_cidadao_master` (principal atual), `co_cidadao_unificado` (principal da unificação em que entrou), `nu_cpf`, `nu_cns` |
| `tb_prontuario` | um prontuário por cadastro | `co_seq_prontuario`, `co_cidadao`, `co_prontuario_grupo` (prontuário do principal) |
| `tb_prontuario_grupo_historico` | quais prontuários foram agrupados em qual | `co_prontuario_grupo`, `co_prontuario`, `dt_unificacao` |
| `tb_historico_unificacao` | o que a aba **Unificações** do PEC mostra | `co_cidadao_grupo`, `dt_unificacao`, `co_prof` |

### Convenção de status em `tb_cidadao`

| Situação | `st_ativo` | `st_unificado` | `st_ativo_para_exibicao` |
|---|---|---|---|
| Cadastro sozinho (sem unificação) | 1 | 0 | 1 |
| Principal de um grupo unificado | 1 | 1 (às vezes 0) | 1 |
| Cadastro absorvido numa unificação | 0 | 1 | 0 |

### Como a aba "Unificações" é montada

Para cada registro de `tb_historico_unificacao` do grupo, o PEC lista os cadastros cujo `tb_cidadao_grupo.co_cidadao_unificado` é o cadastro dono daquele registro de histórico. Por isso, ao separar um grupo, o novo principal precisa de um registro em `tb_historico_unificacao`; sem ele, a aba fica vazia mesmo com os cadastros agrupados corretamente.

## 2. O que o Desunificador altera

Entrada: principal atual `O`, lista de cadastros a separar `M` (todos do grupo de `O`, sem incluir `O`) e o novo principal `m` (um dos cadastros de `M`).

```sql
-- grupo
UPDATE tb_cidadao_grupo SET co_cidadao_master = m, co_cidadao_unificado = m WHERE co_cidadao IN (M);
-- status
UPDATE tb_cidadao SET st_ativo = 1, st_ativo_para_exibicao = 1, st_unificado = (|M| > 1) WHERE co_seq_cidadao = m;
UPDATE tb_cidadao SET st_unificado = 0 WHERE co_seq_cidadao = O AND <grupo de O ficou só com O>;
-- prontuários
DELETE FROM tb_prontuario_grupo_historico WHERE co_prontuario_grupo = <pront. de O> AND co_prontuario IN (<pront. de M>);
UPDATE tb_prontuario SET co_prontuario_grupo = <pront. de m> WHERE co_cidadao IN (M);
-- histórico (se |M| > 1), copiando data/profissional da unificação de referência
INSERT INTO tb_historico_unificacao VALUES (nextval('sq_histunif_cosqhistunif'), <data>, <grupo de m>, <prof>);
```

Tudo numa transação, com `lock_timeout` de 10 s e `SELECT ... FOR UPDATE` nas linhas do grupo, pré-verificações e pós-verificações (qualquer falha faz `ROLLBACK`).

**Não altera:** atendimentos, fichas CDS, vínculos com equipe, dados socioeconômicos, tabelas de relatório (DW) e nada que já foi enviado ao Centralizador/SISAB.

**Sobre IDs:** `tb_historico_unificacao` usa a sequence `sq_histunif_cosqhistunif`. Já `tb_prontuario_grupo_historico` não tem sequence no banco (o ID é gerado pela aplicação), por isso o programa só **remove** linhas dela e nunca insere, para não arriscar colisão de chave.

## 3. Tabelas ligadas aos cadastros (integridade)

Todas as chaves estrangeiras que apontam para `tb_cidadao`, `tb_cidadao_grupo` e `tb_prontuario` são `ON DELETE NO ACTION`. Como o programa **não apaga** cadastros nem prontuários, nenhuma delas é violada. Nenhuma chave estrangeira aponta para `tb_prontuario_grupo_historico` ou `tb_historico_unificacao`, as únicas tabelas em que o programa apaga ou insere linhas.

### Dados presos ao prontuário (`co_prontuario`)

Seguem o prontuário de origem e, portanto, passam a aparecer no grupo correto sem alteração:

`tb_atend`, `tb_vacinacao`, `tb_agendado`, `tb_antecedente`, `tb_alergia`, `tb_problema`, `tb_medicamento_uso_continuo`, `tb_evolucao_odonto`, `tb_odontograma`, `tb_periograma_*`, `tb_tecido_mole`, `tb_pre_natal`, `tb_exame_requisitado`, `tb_proced_solicitado`, `tb_encaminhamento`, `tb_guia_encaminhamento`, `tb_regulacao`, `tb_cuidado_compartilhado`, `tb_atestado`, `tb_orientacao`, `tb_lembrete`, `tb_risco`, `tb_ivcf`, `tb_mchat`, `tb_neuro_*`, `tb_historico_cabecalho`, `tb_justificativa_prontuario`, `tb_retificacao_atend`, `tb_sinan_notificacao_evolucao`, `tb_solicitacao_esus_reg`, `tb_cds_atend_individual`, `tb_ad_cidadao`, `rl_cds_prontuario_unidade_saud`, `tb_cirurgias_internacoes`.

> Atenção: um atendimento registrado **no prontuário do principal** enquanto as pessoas estavam unificadas fica com o principal. Se ele era da outra pessoa, precisa ser tratado à parte (mover `tb_atend.co_prontuario` exige análise caso a caso).

### Dados presos ao cadastro (`co_cidadao`)

`tb_cidadao_vinculacao_equipe`, `tb_cidadao_nucleo_familiar`, `tb_condicoes_saude_auto`, `tb_info_socio_economicas`, `tb_info_sociodemograficas`, `tb_situacao_rua`, `tb_cidadao_aldeado`, `tb_lista_espera`, `tb_periodo_ausencia`, `tb_pessoa_fisica_imagem`, `tb_justificativa_status_ciddao`, `tb_territorio_cidadao_erro`, `tb_cidadao_unificacao_base`, `tb_ativ_col_*`, `rl_grupo_part_ativ_col_cidadao`.

Normalmente esses dados ficam só no cadastro principal (vieram da Ficha de Cadastro Individual dele). Depois de separar:

- **Vínculo com equipe:** a unificação grava nos cadastros absorvidos um vínculo **sem CNES/INE**. Por isso o novo principal aparece com "Unidade responsável" vazia. Resolve-se com uma nova Ficha de Cadastro Individual feita pelo ACS.
- **Dados socioeconômicos e núcleo familiar** continuam no principal antigo. Confira se pertencem mesmo a ele.

### Cadastro sobrescrito

Se, enquanto unificados, fichas de uma pessoa atualizaram o cadastro da outra, o cadastro fica com nome, mãe, CPF ou endereço trocados. O programa **não corrige** isso. O histórico completo de cada cadastro está em `ta_cidadao` (auditoria por trigger, com `co_tipo_auditoria` `I`/`U` e `dt_auditoria`), o que permite identificar o estado original:

```sql
SELECT dt_auditoria, co_tipo_auditoria, no_cidadao, nu_cpf, nu_cns, no_mae
  FROM ta_cidadao
 WHERE co_seq_cidadao = :cadastro
 ORDER BY dt_auditoria;
```

## 4. Tabelas de relatório (DW): ponto de atenção

O PEC mantém uma cópia dos grupos para relatórios em `tb_dim_cidadao_pec_grupo` (`co_cidadao`, `co_cidadao_master`, `co_fat_cidadao_pec`), ligada a `tb_fat_cidadao_pec` e às tabelas `tb_fat_*`. **O Desunificador não mexe nelas.** Logo após uma separação, os cadastros separados continuam associados ao principal antigo nos relatórios, até o processamento do PEC atualizar.

Não está confirmado que o processamento noturno refaz essa associação (ele é incremental, guiado por `tb_processamento_historico.co_ultimo_registro_processado`). Para verificar se há divergência entre os grupos reais e os de relatório:

```sql
SELECT d.co_cidadao,
       d.co_cidadao_master AS master_relatorio,
       g.co_cidadao_master AS master_real
  FROM tb_dim_cidadao_pec_grupo d
  JOIN tb_cidadao_grupo g ON g.co_cidadao = d.co_cidadao
 WHERE d.co_cidadao_master IS DISTINCT FROM g.co_cidadao_master;
```

Numa base sem separações manuais essa consulta não retorna linhas. Se as linhas dos cadastros separados continuarem aparecendo depois do processamento noturno, procure o suporte do e-SUS APS para reprocessar. **Não é recomendado editar as tabelas de relatório à mão**: elas são geradas pelo PEC e um registro inconsistente pode distorcer indicadores.

## 5. Auditoria

As tabelas alteradas têm triggers de auditoria (`audit_tb_cidadao`, `audit_tb_cidadao_grupo`, `audit_tb_prontuario`, `audit_tb_prontuario_grup_hstrc`). As alterações feitas pelo programa ficam registradas nas tabelas `ta_*` correspondentes, além do log e do backup JSON do próprio programa.

## 6. Como desfazer uma separação

O backup JSON salvo em `backups/` contém as linhas de `tb_cidadao`, `tb_cidadao_grupo`, `tb_prontuario`, `tb_prontuario_grupo_historico` e `tb_historico_unificacao` antes da gravação. Para voltar ao estado anterior, restaure os campos alterados a partir dele (`co_cidadao_master`, `co_cidadao_unificado`, `st_*`, `co_prontuario_grupo`), reinsira as linhas removidas de `tb_prontuario_grupo_historico` e apague a linha criada em `tb_historico_unificacao`. Em caso de dúvida, use o backup completo (`pg_dump`) feito antes.
