# =============================================================
# 06_exportar_powerbi.R
# Objetivo: exportar as tabelas do banco em Parquet para o painel
#           do Power BI, que não lê o arquivo .duckdb direto.
#           A população principal (D1, D2, D9) é marcada aqui, numa
#           coluna, para o painel não ter uma segunda cópia da regra.
#           A community area de cada inspeção (D8) vem da mesma
#           atribuir_area() do relatório e da 04_espacial.qmd.
#           Este script não calcula nenhuma taxa: quem calcula é o
#           painel, com as linhas exportadas.
# Entrada:  dados/banco/inspecoes.duckdb
#           dados/brutos/community_areas_AAAA-MM-DD.csv (o mais recente)
#           notas/validacao.csv (o 05 tem de ter passado)
#           R/funcoes.R (ler_areas(), atribuir_area())
# Saída:    dados/powerbi/inspecoes.parquet
#           dados/powerbi/estabelecimentos.parquet
#           dados/powerbi/violacoes.parquet
#           dados/powerbi/itens_violacao.parquet
#           dados/powerbi/community_areas.parquet (as 77 áreas)
#           dados/powerbi/community_areas.geojson (os limites, para o mapa)
# Rodar:    depois do 05_validar.R. Depois, no Power BI: Atualizar.
# =============================================================

# ---- 0. Pacotes -----------------------------------------------
library(DBI)
library(duckdb)

source("R/funcoes.R")   # ler_areas(), atribuir_area()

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

# D8: limites das community areas, o arquivo mais recente do R/00_baixar.R
arq_limites <- sort(list.files("dados/brutos",
                               pattern = "^community_areas_\\d{4}-\\d{2}-\\d{2}\\.csv$",
                               full.names = TRUE),
                    decreasing = TRUE)[1]
if (is.na(arq_limites)) {
  stop("Limites das community areas não encontrados: rode o R/00_baixar.R ",
       "com baixar_agora <- \"community_areas\".")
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
# community_area: vem da tabela coordenadas_area, montada no
# passo 4. Fica vazia sem coordenadas ou fora do polígono (D8).
consultas <- c(
  inspecoes = "
    SELECT
      i.* EXCLUDE (violations),
      i.dentro_janela
        AND i.avaliou_condicoes
        AND i.tipo_inspecao = 'Rotina' AS populacao_principal,
      c.community_area
    FROM inspecoes AS i
    LEFT JOIN coordenadas_area AS c
      ON  c.longitude = i.longitude
      AND c.latitude  = i.latitude
  ",
  estabelecimentos = "SELECT * FROM estabelecimentos",
  violacoes        = "SELECT * FROM violacoes",
  itens_violacao   = "SELECT * FROM itens_violacao",
  community_areas  = "SELECT numero, community_area FROM areas_r ORDER BY numero"
)

# ---- 4. Exportar ----------------------------------------------
# COPY (consulta) TO 'arquivo' grava o resultado direto em Parquet,
# sem passar pelo R. O Parquet guarda os tipos: data continua data
# e 0/1 continua número, então o Power BI não precisa adivinhar.
con <- dbConnect(duckdb(shared_home = FALSE), arquivo_banco, read_only = TRUE)

# tryCatch(finally = ...): a conexão é fechada mesmo se der erro no
# meio, como no 04.
tryCatch({

  # A área de cada coordenada distinta, pela atribuir_area() (D8).
  # O ponto-no-polígono é feito no R, com o sf; o resultado volta ao
  # DuckDB com duckdb_register(), para o COPY fazer o join em SQL.
  areas <- ler_areas(arq_limites)

  coordenadas <- dbGetQuery(con, "
    SELECT DISTINCT longitude, latitude
    FROM inspecoes
    WHERE longitude IS NOT NULL
      AND latitude  IS NOT NULL
  ")
  coordenadas <- atribuir_area(coordenadas, areas) %>%
    select(longitude, latitude, community_area)

  duckdb_register(con, "coordenadas_area", coordenadas)
  duckdb_register(con, "areas_r", sf::st_drop_geometry(areas))

  for (tabela in names(consultas)) {
    arquivo <- file.path(pasta, paste0(tabela, ".parquet"))
    dbExecute(con, sprintf("COPY (%s) TO '%s' (FORMAT parquet)",
                           consultas[[tabela]], arquivo))

    # ---- 5. Verificação: o arquivo tem as linhas da consulta ----
    # Lê de volta o Parquet gravado e compara com a consulta de origem.
    na_consulta <- dbGetQuery(con, sprintf("SELECT COUNT(*) AS n FROM (%s)",
                                           consultas[[tabela]]))$n
    no_arquivo  <- dbGetQuery(con, sprintf("SELECT COUNT(*) AS n FROM '%s'", arquivo))$n
    if (no_arquivo != na_consulta) {
      stop(arquivo, " tem ", num(no_arquivo), " linhas; a consulta tem ",
           num(na_consulta), ".")
    }
    message("Exportado: ", arquivo, " (", num(no_arquivo), " linhas)")
  }

  arq_inspecoes <- file.path(pasta, "inspecoes.parquet")
  contar_arquivo <- function(condicao) {
    dbGetQuery(con, sprintf("SELECT COUNT(*) AS n FROM '%s' WHERE %s",
                            arq_inspecoes, condicao))$n
  }

  stopifnot(
    # O join da área não pode duplicar inspeções: cada coordenada
    # aparece uma vez só em coordenadas_area
    "o join da área mudou o número de inspeções" =
      contar_arquivo("TRUE") ==
        dbGetQuery(con, "SELECT COUNT(*) AS n FROM inspecoes")$n,
    # As três colunas da regra são NOT NULL no banco (sql/01_tabelas.sql)
    "populacao_principal com valores nulos" =
      contar_arquivo("populacao_principal IS NULL") == 0,
    # D8: sem coordenadas, sem área
    "inspeção sem coordenadas com área" =
      contar_arquivo("(latitude IS NULL OR longitude IS NULL)
                      AND community_area IS NOT NULL") == 0
  )

  # O mapa do painel: os limites em longitude/latitude (EPSG:4326),
  # a projeção que o GeoJSON exige
  arq_geojson <- file.path(pasta, "community_areas.geojson")
  sf::st_write(sf::st_transform(areas, 4326), arq_geojson,
               driver = "GeoJSON", quiet = TRUE)
  message("Exportado: ", arq_geojson, " (", nrow(areas), " áreas)")

  # Só contagens, para conferir com o relatório. Nenhuma taxa.
  message("População principal (D1, D2, D9): ",
          num(contar_arquivo("populacao_principal")), " inspeções; ",
          num(contar_arquivo("populacao_principal AND community_area IS NOT NULL")),
          " com community area (D8)")

}, finally = {
  dbDisconnect(con, shutdown = TRUE)
})
