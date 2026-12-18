# =============================================================
# funcoes.R
# Objetivo: funções usadas por todas as análises.
#           taxa_com_ic(): taxa com intervalo de confiança por
#           bootstrap por estabelecimento, como manda a D10.
#           v_cramer(): tamanho do efeito de um agrupamento (D10).
#           ler_areas() e atribuir_area(): em qual community area
#           cai cada inspeção, por ponto-no-polígono (D8).
# Uso:      source("R/funcoes.R") no início de cada análise.
# Regra:    a função recebe os dados JÁ filtrados pela análise
#           (D1, D2, D9). Ela não escolhe população: só calcula.
# =============================================================

library(dplyr)

# ---- taxa_com_ic() --------------------------------------------
# Taxa de um desfecho 0/1 (ex.: reprovou), por grupo, com intervalo
# de confiança por bootstrap por estabelecimento (D10).
#
# Por que por estabelecimento: as inspeções do mesmo estabelecimento
# não são independentes. Na população principal (D9) são 59.760
# inspeções em 16.424 estabelecimentos, 3,6 por estabelecimento em
# média e até 153. Um intervalo que trata cada inspeção como
# independente (ex.: Wilson) sai estreito demais.
#
# Como funciona o bootstrap: cada réplica sorteia estabelecimentos,
# com reposição, até ter o mesmo número de estabelecimentos dos
# dados, e recalcula a taxa. O estabelecimento sorteado entra com
# TODAS as suas inspeções; sorteado duas vezes, conta duas vezes.
# O intervalo de 95% vai do percentil 2,5% ao 97,5% das réplicas
# (método percentil).
#
# Argumentos:
#   dados       inspeções já filtradas; precisa da coluna estab_id
#   desfecho    nome da coluna 0/1, entre aspas (ex.: "reprovou")
#   grupo       nome da coluna de grupo, entre aspas; NULL = taxa geral
#   referencia  valor do grupo usado como base das diferenças (ex.:
#               "Restaurante"); NULL = sem diferenças
#   n_replicas, semente, nivel, n_minimo: valores fixados pela D10
#
# Devolve uma tabela com uma linha por grupo:
#   n                       inspeções do grupo
#   n_estab                 estabelecimentos distintos do grupo
#   eventos                 inspeções com desfecho = 1
#   taxa_pct                taxa, em %
#   ic_inf_pct, ic_sup_pct  intervalo de confiança, em %
#   dif_pp, dif_ic_inf_pp, dif_ic_sup_pp
#                           diferença para a referência, em pontos
#                           percentuais, com IC (só com referencia)
#   nota                    "n insuficiente" ou "referência"
# Grupo com menos de n_minimo inspeções não tem taxa, eventos nem IC
# reportados (D10): com n pequeno, os eventos já revelariam a taxa.
taxa_com_ic <- function(dados, desfecho, grupo = NULL, referencia = NULL,
                        n_replicas = 1000, semente = 2026,
                        nivel = 0.95, n_minimo = 100) {

  # ---- 1. Conferir a entrada ----------------------------------
  faltando <- setdiff(c(desfecho, grupo, "estab_id"), names(dados))
  if (length(faltando) > 0) {
    stop("Coluna(s) não encontrada(s): ", paste(faltando, collapse = ", "))
  }
  if (nrow(dados) == 0) {
    stop("Os dados estão vazios: confira os filtros da análise.")
  }

  y <- dados[[desfecho]]

  # NA no desfecho quase sempre é inspeção não conclusiva que passou
  # pelo filtro. Em vez de descartar em silêncio, a função para: a
  # análise tem de filtrar avaliou_condicoes de forma explícita (D2).
  if (anyNA(y)) {
    stop("'", desfecho, "' tem NA. A taxa só usa inspeções conclusivas: ",
         "filtre avaliou_condicoes antes (D2).")
  }
  if (!all(y %in% c(0, 1))) {
    stop("'", desfecho, "' só pode valer 0 ou 1.")
  }
  if (!is.null(referencia) && is.null(grupo)) {
    stop("referencia só faz sentido quando há um grupo.")
  }

  # ---- 2. Tabela de trabalho ----------------------------------
  # Inspeção sem licença vira um "estabelecimento" de uma inspeção só
  # (D10). O prefixo não colide com nenhuma licença, que só tem dígitos.
  estab <- dados$estab_id
  sem_licenca <- is.na(estab)
  estab[sem_licenca] <- paste0("sem_licenca_", seq_len(sum(sem_licenca)))

  base <- tibble(
    estab = estab,
    grupo = if (is.null(grupo)) "Total" else dados[[grupo]],
    y     = as.numeric(y)
  )

  # Estimativa pontual: a taxa observada em cada grupo.
  resumo <- base %>%
    group_by(grupo) %>%
    summarise(
      n       = n(),
      n_estab = n_distinct(estab),
      eventos = sum(y),
      .groups = "drop"
    )

  # Para o bootstrap, os dados são resumidos em estabelecimento x grupo:
  # de 59.760 linhas para no máximo uma por par. Sortear um
  # estabelecimento passa a ser só dar peso a essas linhas.
  # na.last = TRUE: um grupo NA, se existir, também ganha um índice.
  grupos <- sort(unique(base$grupo), na.last = TRUE)

  por_estab <- base %>%
    group_by(estab, grupo) %>%
    summarise(eventos = sum(y), n = n(), .groups = "drop") %>%
    mutate(
      i_estab = match(estab, unique(estab)),
      i_grupo = match(grupo, grupos)
    )

  n_e <- max(por_estab$i_estab)

  # ---- 3. Bootstrap por estabelecimento -----------------------
  # tabulate(sample.int(...)) conta quantas vezes cada estabelecimento
  # foi sorteado: 0, 1, 2... Essa contagem é o peso dele na réplica.
  # rowsum() soma eventos e inspeções ponderados dentro de cada grupo.
  # Um grupo que não recebe nenhum estabelecimento numa réplica fica
  # com 0/0 = NaN, e essa réplica é ignorada no intervalo dele.
  #
  # Todos os grupos usam o MESMO sorteio em cada réplica. Assim, quando
  # um estabelecimento aparece em dois grupos (ex.: dois anos), a
  # ligação entre eles é preservada, e o IC da diferença sai certo.
  #
  # withr::with_seed(): a semente da D10 vale só aqui dentro. O mesmo
  # pedido dá sempre o mesmo resultado, não importa o que rodou antes,
  # e o gerador aleatório do resto da análise não é alterado.
  replicas <- withr::with_seed(semente, {
    m <- matrix(NA_real_, nrow = n_replicas, ncol = length(grupos))
    for (b in seq_len(n_replicas)) {
      sorteio   <- tabulate(sample.int(n_e, n_e, replace = TRUE), nbins = n_e)
      peso      <- sorteio[por_estab$i_estab]
      eventos_b <- rowsum(peso * por_estab$eventos, por_estab$i_grupo)
      n_b       <- rowsum(peso * por_estab$n, por_estab$i_grupo)
      m[b, ]    <- eventos_b[, 1] / n_b[, 1]
    }
    m
  })

  # ---- 4. Intervalos ------------------------------------------
  alfa  <- 1 - nivel
  probs <- c(alfa / 2, 1 - alfa / 2)

  limites <- apply(replicas, 2, quantile, probs = probs,
                   na.rm = TRUE, names = FALSE)

  ic <- tibble(
    grupo           = grupos,
    ic_inf          = limites[1, ],
    ic_sup          = limites[2, ],
    replicas_vazias = colSums(is.na(replicas))
  )

  resultado <- resumo %>%
    left_join(ic, by = "grupo") %>%
    mutate(
      suficiente = n >= n_minimo,
      taxa_pct   = if_else(suficiente, 100 * eventos / n, NA_real_),
      ic_inf_pct = if_else(suficiente, 100 * ic_inf, NA_real_),
      ic_sup_pct = if_else(suficiente, 100 * ic_sup, NA_real_),
      eventos    = if_else(suficiente, eventos, NA_real_),
      nota       = if_else(suficiente, NA_character_, "n insuficiente")
    )

  # Grupo reportado que ficou vazio em alguma réplica tem pouquíssimos
  # estabelecimentos: o intervalo dele é pouco confiável.
  instaveis <- resultado$grupo[resultado$suficiente & resultado$replicas_vazias > 0]
  if (length(instaveis) > 0) {
    warning("Grupo(s) sem nenhuma inspeção em parte das réplicas ",
            "(poucos estabelecimentos; IC pouco confiável): ",
            paste(instaveis, collapse = ", "))
  }

  # ---- 5. Diferenças para a referência (D10) ------------------
  # A diferença é calculada dentro de cada réplica (grupo menos
  # referência, no mesmo sorteio) e o IC sai dos percentis dessas
  # diferenças. Não é a diferença entre os ICs de cada grupo.
  colunas_dif <- character(0)

  if (!is.null(referencia)) {
    j <- match(referencia, grupos)
    if (is.na(j)) {
      stop("A referência '", referencia, "' não existe na coluna ", grupo, ".")
    }
    linha_ref <- which(resultado$grupo == referencia)
    if (!resultado$suficiente[linha_ref]) {
      stop("A referência '", referencia, "' tem menos de ", n_minimo,
           " inspeções: escolha outra.")
    }

    # sweep(..., 1, ...): em cada réplica (linha), subtrai a taxa da
    # referência daquela mesma réplica de todos os grupos.
    dif_replicas <- 100 * sweep(replicas, 1, replicas[, j])
    limites_dif  <- apply(dif_replicas, 2, quantile, probs = probs,
                          na.rm = TRUE, names = FALSE)

    taxa_ref <- resultado$taxa_pct[linha_ref]

    resultado <- resultado %>%
      left_join(tibble(grupo         = grupos,
                       dif_ic_inf_pp = limites_dif[1, ],
                       dif_ic_sup_pp = limites_dif[2, ]),
                by = "grupo") %>%
      mutate(
        eh_ref        = row_number() == linha_ref,
        dif_pp        = if_else(suficiente, taxa_pct - taxa_ref, NA_real_),
        dif_ic_inf_pp = if_else(suficiente & !eh_ref, dif_ic_inf_pp, NA_real_),
        dif_ic_sup_pp = if_else(suficiente & !eh_ref, dif_ic_sup_pp, NA_real_),
        nota          = if_else(eh_ref, "referência", nota)
      )

    colunas_dif <- c("dif_pp", "dif_ic_inf_pp", "dif_ic_sup_pp")
  }

  # ---- 6. Saída -----------------------------------------------
  resultado <- resultado %>%
    select(grupo, n, n_estab, eventos, taxa_pct, ic_inf_pct, ic_sup_pct,
           all_of(colunas_dif), nota)

  # A coluna de grupo volta com o nome original (ex.: risco), para a
  # tabela poder ser juntada a outras.
  if (!is.null(grupo)) {
    names(resultado)[names(resultado) == "grupo"] <- grupo
  }

  resultado
}

# ---- v_cramer() -----------------------------------------------
# V de Cramér entre um grupo e um desfecho 0/1: o tamanho do efeito
# em um número só, de 0 (todos os grupos com a mesma taxa) a 1 (o
# grupo determina o desfecho). A D10 o usa ao lado das diferenças em
# pontos percentuais.
#
# Fórmula: V = raiz(qui² / (n * (min(linhas, colunas) - 1))). Com o
# desfecho 0/1 a tabela tem 2 colunas, então V = raiz(qui² / n).
#
# Leitura: com desfecho 0/1, qui²/n é exatamente a fração da variância
# do desfecho explicada pelo grupo:
#   qui²/n = soma dos grupos de (n_g / n) * (p_g - p)^2 / (p * (1 - p))
# O numerador é a variância entre as taxas dos grupos; o denominador,
# a variância do desfecho. Logo V² é a parte explicada: V = 0,10 quer
# dizer que o grupo explica 1% da variância.
#
# Só entram os grupos com n >= n_minimo, os mesmos que têm taxa na
# tabela (D10). Assim V resume exatamente os grupos reportados.
#
# Sem IC: V é um resumo secundário. A incerteza das comparações está
# nas diferenças com IC da taxa_com_ic().
#
# Devolve uma linha: grupos usados, n usado, v e v2_pct (V² em %).
v_cramer <- function(dados, desfecho, grupo, n_minimo = 100) {

  faltando <- setdiff(c(desfecho, grupo), names(dados))
  if (length(faltando) > 0) {
    stop("Coluna(s) não encontrada(s): ", paste(faltando, collapse = ", "))
  }
  y <- dados[[desfecho]]
  if (anyNA(y)) {
    stop("'", desfecho, "' tem NA: filtre avaliou_condicoes antes (D2).")
  }
  if (!all(y %in% c(0, 1))) stop("'", desfecho, "' só pode valer 0 ou 1.")

  por_grupo <- tibble(grupo = dados[[grupo]], y = as.numeric(y)) %>%
    group_by(grupo) %>%
    summarise(n = n(), p = mean(y), .groups = "drop") %>%
    filter(n >= n_minimo)

  if (nrow(por_grupo) < 2) {
    stop("O V de Cramér precisa de pelo menos 2 grupos com ", n_minimo,
         " inspeções ou mais.")
  }

  n <- sum(por_grupo$n)
  p <- sum(por_grupo$n * por_grupo$p) / n     # taxa geral dos grupos usados
  if (p == 0 || p == 1) stop("O desfecho não varia: o V não está definido.")

  qui2_sobre_n <- sum(por_grupo$n / n * (por_grupo$p - p)^2) / (p * (1 - p))

  tibble(grupos = nrow(por_grupo), n = n,
         v = sqrt(qui2_sobre_n), v2_pct = 100 * qui2_sobre_n)
}

# ---- ler_areas() e atribuir_area() ----------------------------
# Localização das inspeções (D8), usada pela 04_espacial.qmd, pelo
# relatório e pelo 06_exportar_powerbi.R. Ficam aqui para a regra
# existir num lugar só.
#
# O pacote sf é chamado com sf:: em vez de library(sf): quem só usa
# taxa_com_ic() não precisa carregá-lo.

# Nomes em caixa normal; a caixa normal estraga dois nomes, restaurados aqui
nome_area <- function(x) {
  x <- stringr::str_to_title(x)
  x <- sub("^Mckinley", "McKinley", x)
  sub("^Ohare$", "O'Hare", x)
}

# Lê o CSV de limites baixado pelo 00_baixar.R e devolve as 77 áreas
# como objeto sf, na projeção EPSG:3435 (Illinois East, em pés), em
# ordem de número. A ordem importa: atribuir_area() usa a posição da
# área para desempatar a divisa.
ler_areas <- function(arq_limites) {

  limites <- readr::read_csv(arq_limites, show_col_types = FALSE)
  stopifnot("colunas dos limites mudaram" =
              all(c("the_geom", "AREA_NUMBE", "COMMUNITY") %in% names(limites)))

  areas <- sf::st_sf(
    numero         = as.integer(limites$AREA_NUMBE),
    community_area = nome_area(limites$COMMUNITY),
    geometry       = sf::st_as_sfc(limites$the_geom, crs = 4326)   # texto WKT, longitude/latitude
  ) %>%
    sf::st_transform(3435) %>%                                     # D8: Illinois East, em pés
    arrange(numero)

  stopifnot(
    "não são as 77 community areas" = setequal(areas$numero, 1:77),
    "nome de área repetido"         = !anyDuplicated(areas$community_area),
    "geometria inválida"            = all(sf::st_is_valid(areas))
  )
  areas
}

# Acrescenta aos dados três colunas, por ponto-no-polígono:
#   dentro_chicago  o ponto está em alguma área (NA sem coordenadas)
#   na_divisa       o ponto está em mais de uma área
#   community_area  o nome da área (NA fora de Chicago ou sem coordenadas)
# Na divisa, o ponto fica com a área de menor número: uma regra fixa,
# que não olha os resultados (D8).
#
# Argumentos:
#   dados  tabela com as colunas latitude e longitude
#   areas  a saída de ler_areas()
atribuir_area <- function(dados, areas) {

  faltando <- setdiff(c("latitude", "longitude"), names(dados))
  if (length(faltando) > 0) {
    stop("Coluna(s) não encontrada(s): ", paste(faltando, collapse = ", "))
  }
  ja_tem <- intersect(c("dentro_chicago", "na_divisa", "community_area"), names(dados))
  if (length(ja_tem) > 0) {
    stop("Os dados já têm ", paste(ja_tem, collapse = ", "),
         ": atribuir_area() foi chamada duas vezes?")
  }
  if (!identical(areas$numero, sort(areas$numero))) {
    stop("As áreas não estão em ordem de número: use a saída de ler_areas().")
  }

  # Cada coordenada distinta é testada uma vez só: as inspeções do
  # mesmo endereço repetem a mesma coordenada
  coordenadas <- dados %>%
    filter(!is.na(latitude), !is.na(longitude)) %>%
    distinct(longitude, latitude)

  pontos <- sf::st_as_sf(coordenadas, coords = c("longitude", "latitude"),
                         crs = 4326) %>%
    sf::st_transform(3435)

  # Para cada ponto, as áreas que o contêm. st_intersects conta a
  # divisa como dentro; como as áreas estão em ordem de número, min()
  # dá a de menor número
  contem   <- sf::st_intersects(pontos, areas)
  primeira <- vapply(contem, function(i) if (length(i) == 0) NA_integer_ else min(i),
                     integer(1))

  coordenadas <- coordenadas %>%
    mutate(dentro_chicago = lengths(contem) > 0,
           na_divisa      = lengths(contem) > 1,
           community_area = areas$community_area[primeira])

  n_antes <- nrow(dados)
  dados   <- left_join(dados, coordenadas, by = c("longitude", "latitude"))

  # D8: dentro_chicago é NA só sem coordenadas; community_area só existe dentro
  sem_coordenadas <- is.na(dados$latitude) | is.na(dados$longitude)
  stopifnot(
    "o join das coordenadas mudou o número de linhas" = nrow(dados) == n_antes,
    "dentro_chicago NA fora do caso sem coordenadas"  =
      identical(is.na(dados$dentro_chicago), sem_coordenadas),
    "community_area incoerente com dentro_chicago"    =
      identical(!is.na(dados$community_area), dados$dentro_chicago %in% TRUE)
  )
  dados
}
