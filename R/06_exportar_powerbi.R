# =============================================================
# 06_exportar_powerbi.R
# Objetivo: exportar as tabelas do banco em Parquet para o painel
#           do Power BI, que não lê o arquivo .duckdb direto.
#           A população principal (D1, D2, D9) é marcada aqui, numa
#           coluna, para o painel não ter uma segunda cópia da regra.
#           Este script não calcula nenhuma taxa: quem calcula é o
#           painel, com as linhas exportadas.
# Entrada:  dados/banco/inspecoes.duckdb
#           notas/validacao.csv (o 05 tem de ter passado)
# Saída:    dados/powerbi/inspecoes.parquet
#           dados/powerbi/estabelecimentos.parquet
#           dados/powerbi/violacoes.parquet
#           dados/powerbi/itens_violacao.parquet
# Rodar:    depois do 05_validar.R. Depois, no Power BI: Atualizar.
# =============================================================

# ---- 0. Pacotes -----------------------------------------------
library(DBI)
library(duckdb)

# Formata números para as mensagens (ex.: 318.065).
num <- function(x) format(x, big.mark = ".", decimal.mark = ",")

# ---- 1. Trava: só exporta um banco que passou no 05 -----------
# Mesma trava do relatório: o painel não pode mostrar dados que a
# validação não aprovou.
arquivo_banco     <- "dados/banco/inspecoes.duckdb"
arquivo_validacao <- "notas/validacao.csv"

faltando <- c(arquivo_banco, arquivo_validacao)
faltando <- faltando[!file.exists(faltando)]
if (length(faltando) > 0) {
  stop("Arquivos não encontrados: ", paste(faltando, collapse = ", "),
       ". Rode os scripts anteriores (01 a 05).")
}

validacao <- read.csv(arquivo_validacao, encoding = "UTF-8")
falhas <- sum(startsWith(validacao$status, "FALHOU"))
if (falhas > 0) {
  stop("A validação tem ", falhas, " falha(s): corrija e rode R/05_validar.R antes.")
}
# A validação tem de ser posterior ao banco que ela validou
if (file.mtime(arquivo_validacao) < file.mtime(arquivo_banco)) {
  stop("O banco mudou depois da última validação: rode R/05_validar.R de novo.")
}

# ---- 2. Pasta de saída, recriada do zero ----------------------
# Como o banco no 04: sem restos de uma exportação antiga
# (análise viva). A pasta fica dentro de dados/, fora do Git.
pasta <- "dados/powerbi"
unlink(pasta, recursive = TRUE)
dir.create(pasta, recursive = TRUE)

# ---- 3. O que vai para cada arquivo ---------------------------
# inspecoes: sem a coluna violations, o texto bruto das violações.
# Ela é a coluna mais pesada e o painel não a usa: as violações
# já vão separadas, uma por linha, em violacoes.parquet.
# populacao_principal: a regra da população da taxa principal,
# igual ao filter() do relatório (D1, D2, D9). O painel filtra por
# esta coluna em vez de repetir as três condições no DAX.
consultas <- c(
  inspecoes = "
    SELECT
      * EXCLUDE (violations),
      dentro_janela
        AND avaliou_condicoes
        AND tipo_inspecao = 'Rotina' AS populacao_principal
    FROM inspecoes
  ",
  estabelecimentos = "SELECT * FROM estabelecimentos",
  violacoes        = "SELECT * FROM violacoes",
  itens_violacao   = "SELECT * FROM itens_violacao"
)

# ---- 4. Exportar ----------------------------------------------
# COPY (consulta) TO 'arquivo' grava o resultado direto em Parquet,
# sem passar pelo R. O Parquet guarda os tipos: data continua data
# e 0/1 continua número, então o Power BI não precisa adivinhar.
con <- dbConnect(duckdb(shared_home = FALSE), arquivo_banco, read_only = TRUE)

# tryCatch(finally = ...): a conexão é fechada mesmo se der erro no
# meio, como no 04.
tryCatch({

  for (tabela in names(consultas)) {
    arquivo <- file.path(pasta, paste0(tabela, ".parquet"))
    dbExecute(con, sprintf("COPY (%s) TO '%s' (FORMAT parquet)",
                           consultas[[tabela]], arquivo))

    # ---- 5. Verificação: o arquivo tem as linhas do banco -----
    # Lê de volta o Parquet gravado e compara com a tabela de origem.
    no_banco <- dbGetQuery(con, paste("SELECT COUNT(*) AS n FROM", tabela))$n
    no_arquivo <- dbGetQuery(con, sprintf("SELECT COUNT(*) AS n FROM '%s'", arquivo))$n
    if (no_arquivo != no_banco) {
      stop(arquivo, " tem ", num(no_arquivo), " linhas; o banco tem ",
           num(no_banco), ".")
    }
    message("Exportado: ", arquivo, " (", num(no_arquivo), " linhas)")
  }

  # A coluna nova não pode ter nulos: as três colunas da regra são
  # NOT NULL no banco (sql/01_tabelas.sql).
  sem_marca <- dbGetQuery(con, sprintf(
    "SELECT COUNT(*) AS n FROM '%s' WHERE populacao_principal IS NULL",
    file.path(pasta, "inspecoes.parquet")
  ))$n
  stopifnot("populacao_principal com valores nulos" = sem_marca == 0)

  # Só uma contagem, para conferir com o relatório. Nenhuma taxa.
  n_principal <- dbGetQuery(con, sprintf(
    "SELECT COUNT(*) AS n FROM '%s' WHERE populacao_principal",
    file.path(pasta, "inspecoes.parquet")
  ))$n
  message("População principal (D1, D2, D9): ", num(n_principal), " inspeções")

}, finally = {
  dbDisconnect(con, shutdown = TRUE)
})
