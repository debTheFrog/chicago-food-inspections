# =============================================================
# 05_validar.R
# Objetivo: portão antes das análises. Confere, de ponta a ponta:
#           A. que a origem dos dados é a certa;
#           B. que a cadeia de arquivos está atualizada;
#           C. que as regras das decisões valem no banco, que é o
#              que as análises leem;
#           D. sinais de que algo pode estar estranho (só avisa).
#           As regras do bloco C são refeitas em SQL, de forma
#           independente do R que as criou no 02, 03 e 04. Se as duas
#           implementações concordam, é difícil haver erro dos dois
#           lados. Este script não calcula nenhuma taxa.
# Entrada:  dados/brutos/food_inspections_AAAA-MM-DD.csv (o mais recente)
#           dados/processados/inspecoes_lidas.rds, inspecoes_limpas.rds,
#           violacoes.rds
#           dados/banco/inspecoes.duckdb
#           notas/log_downloads.csv, notas/funil_limpeza.csv,
#           notas/funil_violacoes.csv, notas/mapa_facility_type.csv,
#           notas/mapa_inspection_type.csv
# Saída:    notas/validacao.csv (uma linha por verificação)
#           notas/contagem_mensal.csv (base do aviso "o passado mudou")
# Rodar:    depois do 04_banco.R. Toda análise começa depois de o 05
#           passar.
# Regra:    cada verificação conta os PROBLEMAS (linhas que quebram a
#           regra); o esperado é sempre 0. Falha nos blocos A a C para
#           o script; o bloco D só avisa.
# =============================================================

# ---- 0. Pacotes -----------------------------------------------
library(dplyr)
library(stringr)
library(readr)
library(DBI)
library(duckdb)

# Formata números para as mensagens (ex.: 318.065).
num <- function(x) format(x, big.mark = ".", decimal.mark = ",")

# ---- 1. Entradas ----------------------------------------------
# O CSV mais recente, pela mesma regra do 01_ler.R: datas no formato
# AAAA-MM-DD ordenam igual ao tempo, então o maior nome é o mais novo.
arquivos_csv <- list.files(
  path       = "dados/brutos",
  pattern    = "^food_inspections_\\d{4}-\\d{2}-\\d{2}\\.csv$",
  full.names = TRUE
)
if (length(arquivos_csv) == 0) {
  stop("Nenhum CSV bruto em dados/brutos. Rode R/00_baixar.R primeiro.")
}
arquivo_csv   <- max(arquivos_csv)
data_download <- as.Date(str_extract(basename(arquivo_csv), "\\d{4}-\\d{2}-\\d{2}"))

entradas <- c(
  lidas      = "dados/processados/inspecoes_lidas.rds",
  limpas     = "dados/processados/inspecoes_limpas.rds",
  violacoes  = "dados/processados/violacoes.rds",
  banco      = "dados/banco/inspecoes.duckdb",
  log        = "notas/log_downloads.csv",
  funil_limp = "notas/funil_limpeza.csv",
  funil_viol = "notas/funil_violacoes.csv",
  mapa_estab = "notas/mapa_facility_type.csv",
  mapa_tipo  = "notas/mapa_inspection_type.csv"
)
faltando <- entradas[!file.exists(entradas)]
if (length(faltando) > 0) {
  stop("Arquivos não encontrados: ", paste(faltando, collapse = ", "),
       ". Rode os scripts 01 a 04 primeiro.")
}

# Da base lida, só o número de linhas interessa.
n_lidas   <- nrow(readRDS(entradas[["lidas"]]))
limpas    <- readRDS(entradas[["limpas"]])
violacoes <- readRDS(entradas[["violacoes"]])

log_downloads <- read_csv(entradas[["log"]],
                          col_types = cols(.default = col_character()))

funis <- bind_rows(
  read_csv(entradas[["funil_limp"]], col_types = "cd") %>%
    mutate(arquivo = "funil_limpeza.csv"),
  read_csv(entradas[["funil_viol"]], col_types = "cd") %>%
    mutate(arquivo = "funil_violacoes.csv")
)

# ---- 2. Registro das verificações -----------------------------
# Toda verificação vira uma linha da mesma tabela. Assim o script
# roda TODAS antes de decidir: se três falharem, aparecem as três.
registrar <- function(bloco, decisao, texto, problemas, gravidade = "erro") {
  tibble(bloco = bloco, decisao = decisao, verificacao = texto,
         problemas = problemas, gravidade = gravidade)
}

# ---- 3. Bloco A: a origem é a certa ---------------------------
# MD5 é a impressão digital do arquivo: se um único byte mudar, ele
# muda. Igual ao do log = o bruto é exatamente o que foi baixado.
linha_log <- log_downloads %>%
  filter(arquivo == arquivo_csv) %>%
  slice_tail(n = 1)
md5_atual <- unname(tools::md5sum(arquivo_csv))

bloco_a <- bind_rows(
  registrar("A. Origem", "-",
            paste0("CSV mais recente está no log: ", basename(arquivo_csv)),
            as.numeric(nrow(linha_log) == 0)),
  registrar("A. Origem", "-",
            "MD5 do CSV igual ao do log (arquivo íntegro)",
            as.numeric(nrow(linha_log) == 0 || linha_log$md5 != md5_atual)),
  registrar("A. Origem", "-",
            "inspeções com data depois do download ou antes de 2010",
            sum(limpas$data_inspecao > data_download |
                  limpas$data_inspecao < as.Date("2010-01-01")))
)

# ---- 4. Valores recalculados em R -----------------------------
# D1: data de corte = último dia do mês anterior ao da inspeção mais
# recente. Ela entra nas regras do bloco C no lugar de {corte}.
data_corte <- as.Date(format(max(limpas$data_inspecao), "%Y-%m-01")) - 1
corte_sql  <- paste0("DATE '", format(data_corte, "%Y-%m-%d"), "'")

# D6: o N refeito em R (dplyr), para comparar com o do SQL (04).
# quantile() usa por padrão a interpolação linear, a mesma do
# QUANTILE_CONT do DuckDB.
fails_d6 <- limpas %>%
  filter(!is.na(estab_id)) %>%
  arrange(estab_id, data_inspecao, inspection_id) %>%
  group_by(estab_id) %>%
  mutate(dias_ate_seguinte = as.numeric(lead(data_inspecao) - data_inspecao)) %>%
  ungroup() %>%
  filter(resultado == "Fail", dentro_janela, data_inspecao <= data_corte - 180)

n_dias_r <- min(ceiling(quantile(fails_d6$dias_ate_seguinte, 0.95,
                                 na.rm = TRUE, names = FALSE)), 180)

# ---- 5. Blocos B e C: o banco ---------------------------------
# Aberto só para leitura: a validação nunca altera o que valida.
con <- dbConnect(duckdb(shared_home = FALSE), entradas[["banco"]],
                 read_only = TRUE)

# Roda uma consulta que devolve uma coluna n. Se a consulta der erro
# (ex.: coluna renomeada), devolve NA, e a verificação conta como
# falha em vez de interromper as outras.
consultar <- function(sql) {
  sql <- gsub("{corte}", corte_sql, sql, fixed = TRUE)
  tryCatch(dbGetQuery(con, sql)$n, error = function(e) NA_real_)
}

regra_sql <- function(decisao, texto, sql) {
  registrar("C. Regras", decisao, texto, consultar(sql))
}

tryCatch({

  # ---- 5.1 Bloco B: a cadeia está atualizada ------------------
  # Cada arquivo de dados/ tem de ser mais novo que a sua entrada.
  # É o que pega o "rodei o 02 e esqueci o 03 e o 04". Mapas e .sql
  # ficam de fora: estão no Git, e um checkout muda a data deles sem
  # mudar o conteúdo (o conteúdo dos mapas é conferido na D5).
  cadeia <- tibble(
    entrada = c(arquivo_csv, entradas[["lidas"]], entradas[["limpas"]],
                entradas[["violacoes"]]),
    saida   = c(entradas[["lidas"]], entradas[["limpas"]],
                entradas[["violacoes"]], entradas[["banco"]]),
    script  = c("01_ler.R", "02_limpar.R", "03_separar_violacoes.R",
                "04_banco.R")
  )

  # O funil versionado tem de bater com o banco atual. Os números do
  # banco vêm de consultas novas, não dos scripts que gravaram o funil.
  funil_esperado <- tribble(
    ~arquivo,              ~etapa,                                      ~valor,
    "funil_limpeza.csv",   "Linhas lidas",                              n_lidas,
    "funil_limpeza.csv",   "Após remover cópias exatas (D4)",           consultar("SELECT COUNT(*) AS n FROM inspecoes"),
    "funil_limpeza.csv",   "Dentro da janela (D1)",                     consultar("SELECT COUNT(*) AS n FROM inspecoes WHERE dentro_janela"),
    "funil_limpeza.csv",   "Conclusivas na janela (D2)",                consultar("SELECT COUNT(*) AS n FROM inspecoes WHERE dentro_janela AND avaliou_condicoes"),
    "funil_limpeza.csv",   "Rotina conclusiva na janela (D9)",          consultar("SELECT COUNT(*) AS n FROM inspecoes WHERE dentro_janela AND avaliou_condicoes AND tipo_inspecao = 'Rotina'"),
    "funil_violacoes.csv", "Inspeções pós-07/2018 (D1)",                consultar("SELECT COUNT(*) AS n FROM inspecoes WHERE periodo = 'pos_2018'"),
    "funil_violacoes.csv", "Conclusivas (D7)",                          consultar("SELECT COUNT(*) AS n FROM inspecoes WHERE periodo = 'pos_2018' AND avaliou_condicoes"),
    "funil_violacoes.csv", "Conclusivas com violação registrada",       consultar("SELECT COUNT(DISTINCT inspection_id) AS n FROM violacoes"),
    "funil_violacoes.csv", "Violações registradas (linhas da tabela)",  consultar("SELECT COUNT(*) AS n FROM violacoes"),
    "funil_violacoes.csv", "Itens distintos (soma de n_violacoes)",     consultar("SELECT COUNT(*) AS n FROM (SELECT DISTINCT inspection_id, numero FROM violacoes) AS t")
  ) %>%
    left_join(funis, by = c("arquivo", "etapa"))

  bloco_b <- bind_rows(
    registrar("B. Cadeia", "-",
              paste0(basename(cadeia$saida), " mais novo que ",
                     basename(cadeia$entrada), " (senão, rode do ",
                     cadeia$script, " em diante)"),
              as.numeric(file.mtime(cadeia$saida) < file.mtime(cadeia$entrada))),
    registrar("B. Cadeia", "-", "inspecoes no banco = inspecoes_limpas.rds",
              abs(consultar("SELECT COUNT(*) AS n FROM inspecoes") - nrow(limpas))),
    registrar("B. Cadeia", "-", "violacoes no banco = violacoes.rds",
              abs(consultar("SELECT COUNT(*) AS n FROM violacoes") - nrow(violacoes))),
    # Etapa que sumiu do funil (NA) conta como 1 problema.
    registrar("B. Cadeia", "-",
              paste0(funil_esperado$arquivo, ": ", funil_esperado$etapa,
                     " confere com o banco"),
              if_else(is.na(funil_esperado$linhas), 1,
                      abs(funil_esperado$linhas - funil_esperado$valor)))
  )

  # ---- 5.2 Bloco C: as regras valem no banco ------------------
  # Cada consulta conta as linhas que DESOBEDECEM à regra.
  # IS DISTINCT FROM: em SQL, NULL = NULL não dá TRUE, dá NULL, e a
  # linha escaparia da contagem em silêncio. IS DISTINCT FROM trata
  # NULL como valor: só é TRUE quando os dois lados diferem de fato.
  d6 <- dbGetQuery(con, "SELECT data_corte, n_dias FROM parametros_d6")

  bloco_c <- bind_rows(

    # D1: período
    regra_sql("D1", "periodo coerente com a data", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE periodo IS DISTINCT FROM
            CASE WHEN data_inspecao < DATE '2018-07-01'
                 THEN 'pre_2018' ELSE 'pos_2018' END"),
    regra_sql("D1", "mes_incompleto = inspeção depois da data de corte", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE mes_incompleto IS DISTINCT FROM (data_inspecao > {corte})"),
    regra_sql("D1", "dentro_janela = de 01/07/2018 até a data de corte", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE dentro_janela IS DISTINCT FROM
            (data_inspecao >= DATE '2018-07-01' AND data_inspecao <= {corte})"),
    registrar("C. Regras", "D1",
              "data de corte do banco = regra da D1 recalculada em R",
              as.numeric(d6$data_corte != data_corte)),

    # D2: denominador
    regra_sql("D2", "resultado é uma das 7 categorias conhecidas", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE resultado NOT IN ('Pass', 'Pass w/ Conditions', 'Fail',
                              'Out of Business', 'No Entry', 'Not Ready',
                              'Business Not Located')"),
    regra_sql("D2", "avaliou_condicoes = Pass, Pass w/ Conditions ou Fail", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE avaliou_condicoes IS DISTINCT FROM
            (resultado IN ('Pass', 'Pass w/ Conditions', 'Fail'))"),

    # D3: desfechos
    regra_sql("D3", "reprovou e nao_conforme coerentes com o resultado", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE reprovou IS DISTINCT FROM
              CASE WHEN resultado = 'Fail' THEN 1
                   WHEN resultado IN ('Pass', 'Pass w/ Conditions') THEN 0 END
         OR nao_conforme IS DISTINCT FROM
              CASE WHEN resultado IN ('Fail', 'Pass w/ Conditions') THEN 1
                   WHEN resultado = 'Pass' THEN 0 END"),

    # D4: estabelecimento
    # GROUP BY ALL agrupa por todas as colunas do SELECT, que aqui são
    # todas as da tabela menos o ID (EXCLUDE): grupo com mais de uma
    # linha é cópia exata.
    regra_sql("D4", "nenhuma cópia exata (grupos de linhas iguais, exceto o ID)", "
      SELECT COUNT(*) AS n FROM (
        SELECT * EXCLUDE (inspection_id), COUNT(*) AS vezes
        FROM inspecoes
        GROUP BY ALL
        HAVING COUNT(*) > 1
      ) AS t"),
    regra_sql("D4", "estab_id = licença, ou NULL se a licença é vazia ou \"0\"", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE estab_id IS DISTINCT FROM
            CASE WHEN license_number IS NULL OR license_number = '0' THEN NULL
                 ELSE license_number END"),
    regra_sql("D4", "possivel_duplicata recalculada (licença + data + tipo + resultado)", "
      SELECT COUNT(*) AS n FROM (
        SELECT
          possivel_duplicata,
          estab_id IS NOT NULL
            AND COUNT(*) OVER (PARTITION BY estab_id, data_inspecao,
                                            inspection_type, resultado) > 1
            AS esperado
        FROM inspecoes
      ) AS t
      WHERE possivel_duplicata IS DISTINCT FROM esperado"),
    regra_sql("D4", "licenca_multi_endereco recalculada", "
      WITH por_licenca AS (
        SELECT estab_id, COUNT(DISTINCT address) > 1 AS esperado
        FROM inspecoes
        WHERE estab_id IS NOT NULL
        GROUP BY estab_id
      )
      SELECT COUNT(*) AS n
      FROM inspecoes AS i
      LEFT JOIN por_licenca AS p ON p.estab_id = i.estab_id
      WHERE i.licenca_multi_endereco IS DISTINCT FROM p.esperado"),

    # D5: agrupamentos
    # Os mapas são lidos pelo próprio DuckDB (read_csv), não pelo R:
    # se alguém editou um mapa e não rodou o 02, aparece aqui.
    regra_sql("D5", "grupo_estabelecimento = mapa_facility_type.csv atual", "
      SELECT COUNT(*) AS n
      FROM inspecoes AS i
      LEFT JOIN read_csv('notas/mapa_facility_type.csv',
                         header = true, all_varchar = true) AS m
        ON m.valor_original = i.facility_type
      WHERE i.grupo_estabelecimento IS DISTINCT FROM
            CASE WHEN i.facility_type IS NULL THEN 'Desconhecido'
                 ELSE COALESCE(m.grupo, 'Outros') END"),
    regra_sql("D5", "tipo_inspecao = mapa_inspection_type.csv atual", "
      SELECT COUNT(*) AS n
      FROM inspecoes AS i
      LEFT JOIN read_csv('notas/mapa_inspection_type.csv',
                         header = true, all_varchar = true) AS m
        ON m.valor_original = i.inspection_type
      WHERE i.tipo_inspecao IS DISTINCT FROM
            CASE WHEN i.inspection_type IS NULL THEN 'Desconhecido'
                 ELSE COALESCE(m.grupo, 'Outros') END"),
    regra_sql("D5", "risco coerente com risk", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE risco IS DISTINCT FROM
            CASE risk WHEN 'Risk 1 (High)'   THEN 'Alto'
                      WHEN 'Risk 2 (Medium)' THEN 'Médio'
                      WHEN 'Risk 3 (Low)'    THEN 'Baixo'
                      ELSE 'Desconhecido' END"),
    regra_sql("D5", "suspeita_intoxicacao = FOOD POISONING ou SFP no tipo", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE suspeita_intoxicacao IS DISTINCT FROM
            COALESCE(regexp_matches(inspection_type,
                                    'FOOD POISONING|\\bSFP\\b'), FALSE)"),

    # D6: reinspeção -> origem
    regra_sql("D6", "toda reinspeção com licença aparece uma vez na view", "
      SELECT COUNT(*) AS n FROM (
        SELECT i.inspection_id, COUNT(r.inspection_id) AS vezes
        FROM inspecoes AS i
        LEFT JOIN reinspecoes_origem AS r ON r.inspection_id = i.inspection_id
        WHERE i.tipo_inspecao = 'Reinspeção' AND i.estab_id IS NOT NULL
        GROUP BY i.inspection_id
      ) AS t
      WHERE vezes <> 1"),
    # A view acha a última conclusiva anterior com LAST_VALUE. Aqui ela
    # é achada por outro caminho: junta cada reinspeção a TODAS as
    # conclusivas anteriores do mesmo estabelecimento e fica com a
    # mais recente (ROW_NUMBER). Origem e motivo têm de bater.
    regra_sql("D6", "ligação refeita por outro caminho bate com a view (origem e motivo)", "
      WITH anteriores AS (
        SELECT
          r.inspection_id,
          m.inspection_id                   AS id_m,
          m.resultado                       AS resultado_m,
          r.data_inspecao - m.data_inspecao AS dias,
          ROW_NUMBER() OVER (
            PARTITION BY r.inspection_id
            ORDER BY m.data_inspecao DESC, m.inspection_id DESC
          ) AS posicao
        FROM reinspecoes_origem AS r
        JOIN inspecoes AS m
          ON m.estab_id = r.estab_id
         AND m.avaliou_condicoes
         AND (m.data_inspecao < r.data_inspecao
              OR (m.data_inspecao = r.data_inspecao
                  AND m.inspection_id < r.inspection_id))
      ),
      esperado AS (
        SELECT
          r.id_origem,
          r.motivo_sem_origem,
          a.id_m,
          CASE
            WHEN a.id_m IS NULL THEN 'sem conclusiva anterior'
            WHEN a.resultado_m NOT IN ('Fail', 'Pass w/ Conditions')
              THEN 'anterior foi Pass'
            WHEN a.dias > p.n_dias THEN 'anterior a mais de N dias'
          END AS motivo_esperado
        FROM reinspecoes_origem AS r
        LEFT JOIN anteriores AS a
          ON a.inspection_id = r.inspection_id
         AND a.posicao = 1
        CROSS JOIN parametros_d6 AS p
      )
      SELECT COUNT(*) AS n
      FROM esperado
      WHERE motivo_sem_origem IS DISTINCT FROM motivo_esperado
         OR id_origem IS DISTINCT FROM
            CASE WHEN motivo_esperado IS NULL THEN id_m END"),
    regra_sql("D6", "origem_nao_identificada = sem id_origem = com motivo", "
      SELECT COUNT(*) AS n FROM reinspecoes_origem
      WHERE origem_nao_identificada IS DISTINCT FROM (id_origem IS NULL)
         OR origem_nao_identificada IS DISTINCT FROM (motivo_sem_origem IS NOT NULL)"),
    registrar("C. Regras", "D6", "N recalculado em R = N do banco (SQL)",
              abs(n_dias_r - d6$n_dias)),
    registrar("C. Regras", "D6", "N entre 1 e 180 dias",
              as.numeric(d6$n_dias < 1 | d6$n_dias > 180)),

    # D7: violações
    regra_sql("D7", "violações só de inspeções conclusivas do pós-2018", "
      SELECT COUNT(*) AS n
      FROM violacoes AS v
      JOIN inspecoes AS i ON i.inspection_id = v.inspection_id
      WHERE i.periodo <> 'pos_2018' OR NOT i.avaliou_condicoes"),
    regra_sql("D7", "n_violacoes = itens distintos da tabela violacoes (pós-2018)", "
      WITH itens AS (
        SELECT inspection_id, COUNT(DISTINCT numero) AS n_itens
        FROM violacoes
        GROUP BY inspection_id
      )
      SELECT COUNT(*) AS n
      FROM inspecoes AS i
      LEFT JOIN itens AS t ON t.inspection_id = i.inspection_id
      WHERE i.periodo = 'pos_2018' AND i.avaliou_condicoes
        AND i.n_violacoes IS DISTINCT FROM COALESCE(t.n_itens, 0)"),
    # Recontagem direto do texto, por expressão regular: pega o número
    # no início do texto ou logo depois de cada " | ", e conta os
    # distintos. Vale para os dois períodos.
    regra_sql("D7", "n_violacoes = itens distintos recontados do texto", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE avaliou_condicoes AND violations IS NOT NULL
        AND n_violacoes IS DISTINCT FROM
            len(list_distinct(regexp_extract_all(
              violations, '(?:^|\\| )(\\d+)\\. ', 1)))"),
    regra_sql("D7", "n_violacoes: NULL se não conclusiva; 0 se conclusiva sem texto", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE (n_violacoes IS NULL) IS DISTINCT FROM (NOT avaliou_condicoes)
         OR (avaliou_condicoes
             AND (n_violacoes = 0) IS DISTINCT FROM (violations IS NULL))"),
    regra_sql("D7", "fail_sem_violacao = Fail sem texto de violação", "
      SELECT COUNT(*) AS n FROM inspecoes
      WHERE fail_sem_violacao IS DISTINCT FROM
            (resultado = 'Fail' AND violations IS NULL)")
  )

}, finally = {
  dbDisconnect(con, shutdown = TRUE)
})

# ---- 6. Bloco D: plausibilidade (só avisa) --------------------
# Caixa larga em volta de Chicago: pega erro grosseiro (latitude e
# longitude trocadas, zeros), não decide o que é Chicago (isso é a D8).
fora_da_caixa <- sum(limpas$latitude < 41.5 | limpas$latitude > 42.2 |
                       limpas$longitude < -88.1 | limpas$longitude > -87.4,
                     na.rm = TRUE)

# Volume mensal, sem o mês incompleto (D1).
contagem_mensal <- limpas %>%
  filter(!mes_incompleto) %>%
  count(mes = format(data_inspecao, "%Y-%m"), name = "inspecoes")

# Mês com menos da metade da mediana. A pandemia (03/2020 a 06/2021,
# a mesma da análise de sensibilidade da D1) fica fora da mediana e
# do aviso: ali o volume baixo é real e já é conhecido.
pandemia     <- contagem_mensal$mes >= "2020-03" & contagem_mensal$mes <= "2021-06"
mediana      <- median(contagem_mensal$inspecoes[!pandemia])
meses_baixos <- contagem_mensal$mes[!pandemia &
                                      contagem_mensal$inspecoes < 0.5 * mediana]

# O passado mudou? Compara com as contagens da última validação
# aprovada. Mês completo que muda mais de 1%, ou que some, indica que
# o portal reprocessou o histórico: os números de referência do
# decisoes.md deixam de valer. Na primeira rodada não há comparação.
arquivo_mensal <- "notas/contagem_mensal.csv"
if (file.exists(arquivo_mensal)) {
  meses_mudaram <- read_csv(arquivo_mensal, col_types = "ci") %>%
    left_join(contagem_mensal, by = "mes", suffix = c("_antes", "_agora")) %>%
    filter(is.na(inspecoes_agora) |
             abs(inspecoes_agora - inspecoes_antes) > 0.01 * inspecoes_antes) %>%
    pull(mes)
} else {
  meses_mudaram <- character(0)
}

bloco_d <- bind_rows(
  registrar("D. Plausibilidade", "-",
            "coordenadas fora de uma caixa larga em volta de Chicago",
            fora_da_caixa, gravidade = "aviso"),
  registrar("D. Plausibilidade", "-",
            "meses completos com menos da metade da mediana (fora a pandemia)",
            length(meses_baixos), gravidade = "aviso"),
  registrar("D. Plausibilidade", "-",
            "meses que mudaram mais de 1% ou sumiram desde a última validação",
            length(meses_mudaram), gravidade = "aviso")
)

# ---- 7. Veredito e registro -----------------------------------
verificacoes <- bind_rows(bloco_a, bloco_b, bloco_c, bloco_d) %>%
  mutate(status = case_when(
    is.na(problemas)     ~ "FALHOU (consulta com erro)",
    problemas == 0       ~ "ok",
    gravidade == "aviso" ~ "aviso",
    TRUE                 ~ "FALHOU"
  ))

falhas <- verificacoes %>% filter(str_starts(status, "FALHOU"))
avisos <- verificacoes %>% filter(status == "aviso")

# O registro é gravado sempre, inclusive quando a validação falha.
write_csv(verificacoes, "notas/validacao.csv", na = "")

# A base do "passado mudou" só é atualizada quando a validação passa:
# dados reprovados não podem virar a referência da próxima rodada.
if (nrow(falhas) == 0) {
  write_csv(contagem_mensal, arquivo_mensal)
}

message("Dados: ", basename(arquivo_csv),
        " | data de corte: ", format(data_corte, "%d/%m/%Y"))
message("Verificações: ", nrow(verificacoes),
        " | ok: ", sum(verificacoes$status == "ok"),
        " | avisos: ", nrow(avisos),
        " | falhas: ", nrow(falhas))

if (nrow(avisos) > 0) {
  message("Avisos (não impedem as análises, mas merecem um olhar):")
  message(paste0("  - ", avisos$verificacao, ": ", num(avisos$problemas),
                 collapse = "\n"))
  if (length(meses_baixos) > 0) {
    message("  Meses com volume baixo: ", paste(meses_baixos, collapse = ", "))
  }
  if (length(meses_mudaram) > 0) {
    message("  Meses que mudaram: ", paste(meses_mudaram, collapse = ", "))
  }
}

if (nrow(falhas) > 0) {
  stop("Validação REPROVADA. As análises não devem rodar.\n",
       paste0("  - [", falhas$decisao, "] ", falhas$verificacao, ": ",
              falhas$problemas, collapse = "\n"),
       "\nDetalhes em notas/validacao.csv", call. = FALSE)
}

message("Validação aprovada. Registro em notas/validacao.csv")
