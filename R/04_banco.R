# =============================================================
# 04_banco.R
# Objetivo: montar o banco DuckDB a partir das bases limpas: tabelas
#           com chaves (sql/01_tabelas.sql) e views operacionais com
#           a ligação reinspeção -> origem da D6
#           (sql/02_views_operacionais.sql).
#           Este script não calcula nenhuma taxa. O único número novo
#           é o N da D6, uma escala de tempo em dias.
# Entrada:  dados/processados/inspecoes_limpas.rds
#           dados/processados/violacoes.rds
#           sql/01_tabelas.sql, sql/02_views_operacionais.sql
# Saída:    dados/banco/inspecoes.duckdb
# Rodar:    depois do 03_separar_violacoes.R
# Uso:      nas análises, abrir só para leitura:
#           con <- dbConnect(duckdb(shared_home = FALSE),
#                            "dados/banco/inspecoes.duckdb",
#                            read_only = TRUE)
# =============================================================

# ---- 0. Pacotes -----------------------------------------------
library(DBI)
library(duckdb)

# Formata números para as mensagens (ex.: 318.065).
num <- function(x) format(x, big.mark = ".", decimal.mark = ",")

# ---- 1. Conferir as entradas ----------------------------------
arquivos <- c(
  "dados/processados/inspecoes_limpas.rds",
  "dados/processados/violacoes.rds",
  "sql/01_tabelas.sql",
  "sql/02_views_operacionais.sql"
)
faltando <- arquivos[!file.exists(arquivos)]

if (length(faltando) > 0) {
  stop("Arquivos não encontrados: ", paste(faltando, collapse = ", "),
       ". Rode os scripts anteriores (01 a 03).")
}

inspecoes <- readRDS("dados/processados/inspecoes_limpas.rds")
violacoes <- readRDS("dados/processados/violacoes.rds")

# ---- 2. Rodar um arquivo .sql ---------------------------------
# O DBI executa um comando por vez. Esta função lê o arquivo, apaga
# os comentários (do "--" até o fim da linha) e separa os comandos
# pelo ";" que fecha cada um.
# Por isso os .sql não podem ter ";" nem "--" dentro de textos entre
# aspas (ex.: 'a;b'): o corte quebraria o comando e o DuckDB daria
# erro de sintaxe.
rodar_sql <- function(con, arquivo) {
  texto <- readLines(arquivo, encoding = "UTF-8", warn = FALSE)
  texto <- sub("--.*$", "", texto)
  comandos <- strsplit(paste(texto, collapse = "\n"), ";")[[1]]
  comandos <- trimws(comandos)
  comandos <- comandos[comandos != ""]
  for (comando in comandos) {
    dbExecute(con, comando)
  }
  message("Rodado: ", arquivo, " (", length(comandos), " comandos)")
}

# ---- 3. Montar o banco do zero --------------------------------
# O banco é sempre recriado do zero. Atualizar aos pedaços poderia
# deixar restos de uma versão antiga dos dados (análise viva).
arquivo_banco <- "dados/banco/inspecoes.duckdb"
dir.create("dados/banco", recursive = TRUE, showWarnings = FALSE)
unlink(c(arquivo_banco, paste0(arquivo_banco, ".wal")))

# shared_home = FALSE: o projeto não usa extensões do DuckDB, então
# a pasta temporária basta (e o aviso sobre ela some).
con <- dbConnect(duckdb(shared_home = FALSE), arquivo_banco)

# tryCatch(finally = ...): a conexão é fechada mesmo se der erro no
# meio. Sem isso, o arquivo ficaria travado e a próxima rodada não
# conseguiria apagá-lo.
tryCatch({

  # duckdb_register() entrega o data frame ao DuckDB sem copiar: o SQL
  # passa a enxergá-lo como uma tabela com esse nome.
  duckdb_register(con, "inspecoes_r", inspecoes)
  duckdb_register(con, "violacoes_r", violacoes)

  rodar_sql(con, "sql/01_tabelas.sql")

  duckdb_unregister(con, "inspecoes_r")
  duckdb_unregister(con, "violacoes_r")

  rodar_sql(con, "sql/02_views_operacionais.sql")

  # ---- 4. Verificações ----------------------------------------
  contar <- function(tabela) {
    dbGetQuery(con, paste("SELECT COUNT(*) AS n FROM", tabela))$n
  }
  d6 <- dbGetQuery(con, "SELECT * FROM parametros_d6")

  # As chaves (PRIMARY KEY, REFERENCES, CHECK) já foram conferidas
  # pelo banco na hora do INSERT. Aqui se confere que nada se perdeu.
  stopifnot(
    "inspecoes no banco difere do .rds" =
      contar("inspecoes") == nrow(inspecoes),
    "violacoes no banco difere do .rds" =
      contar("violacoes") == nrow(violacoes),
    "catálogo de violações não tem 64 itens" =
      contar("itens_violacao") == 64,
    "estabelecimentos difere das licenças válidas" =
      contar("estabelecimentos") == length(unique(na.omit(inspecoes$estab_id))),
    "soma de n_inspecoes difere das inspeções com licença" =
      dbGetQuery(con, "SELECT SUM(n_inspecoes) AS n FROM estabelecimentos")$n ==
        sum(!is.na(inspecoes$estab_id)),
    # Mesma regra do 02_limpar.R: dia 1 do mês da inspeção mais
    # recente, menos um dia.
    "data de corte do SQL difere da regra da D1" =
      d6$data_corte ==
        as.Date(format(max(inspecoes$data_inspecao), "%Y-%m-01")) - 1,
    "N da D6 fora de 1 a 180 dias" =
      d6$n_dias >= 1 && d6$n_dias <= 180
  )

  # ---- 5. Resumo ----------------------------------------------
  # Só contagens: quantas reinspeções foram ligadas e por que as
  # outras não foram. Nenhuma taxa.
  reinsp <- dbGetQuery(con, "
    SELECT
      COALESCE(motivo_sem_origem, 'ligada a uma origem') AS situacao,
      COUNT(*) AS n
    FROM reinspecoes_origem
    WHERE dentro_janela
    GROUP BY 1
    ORDER BY n DESC
  ")

  # Reinspeções sem licença válida ficam fora da view (D4). Contá-las
  # fecha o funil: ligadas + sem origem + sem licença = todas.
  reinsp_sem_licenca <- dbGetQuery(con, "
    SELECT COUNT(*) AS n
    FROM inspecoes
    WHERE tipo_inspecao = 'Reinspeção'
      AND estab_id IS NULL
      AND dentro_janela
  ")$n

  stopifnot(
    "funil de reinspeções não fecha com o .rds" =
      sum(reinsp$n) + reinsp_sem_licenca ==
        sum(inspecoes$tipo_inspecao == "Reinspeção" & inspecoes$dentro_janela)
  )

  for (tabela in c("inspecoes", "violacoes", "itens_violacao", "estabelecimentos")) {
    message("Tabela ", tabela, ": ", num(contar(tabela)), " linhas")
  }
  message("D6: data de corte ", format(d6$data_corte, "%d/%m/%Y"),
          "; ", num(d6$fails_usados), " Fails usados (",
          num(d6$fails_sem_seguinte), " sem inspeção seguinte); ",
          "percentil 95 = ", round(d6$p95_dias, 1), " dias; N = ",
          d6$n_dias, " dias")
  message("Reinspeções na janela: ", num(sum(reinsp$n) + reinsp_sem_licenca))
  for (i in seq_len(nrow(reinsp))) {
    message("  ", reinsp$situacao[i], ": ", num(reinsp$n[i]))
  }
  message("  sem licença válida, fora da D6 (D4): ", num(reinsp_sem_licenca))
  message("Salvo em: ", arquivo_banco)

}, finally = {
  dbDisconnect(con, shutdown = TRUE)
})
