# =============================================================
# 02_limpar.R
# Objetivo: aplicar as decisões de notas/decisoes.md à base lida:
#           converter tipos, remover as cópias exatas e criar as
#           colunas de marcação que as análises usam para filtrar.
#           Regra geral: marcar em vez de apagar. A única remoção
#           de linhas é a das cópias exatas (D4).
#           Este script não calcula nenhuma taxa.
# Entrada:  dados/processados/inspecoes_lidas.rds
#           notas/mapa_facility_type.csv   (D5)
#           notas/mapa_inspection_type.csv (D5)
# Saída:    dados/processados/inspecoes_limpas.rds
#           notas/funil_limpeza.csv (linhas em cada etapa)
# Rodar:    depois do 01_ler.R e do 02a_criar_mapas.R
# Nomes:    colunas originais mantêm o nome do portal (em inglês,
#           via clean_names); colunas criadas aqui são em português.
# =============================================================

# ---- 0. Pacotes -----------------------------------------------
library(dplyr)
library(stringr)
library(lubridate)
library(readr)
library(janitor)

# Formata números para as mensagens (ex.: 318.177).
num <- function(x) format(x, big.mark = ".", decimal.mark = ",")

# ---- 1. Ler ---------------------------------------------------
arquivo_lido <- "dados/processados/inspecoes_lidas.rds"

if (!file.exists(arquivo_lido)) {
  stop("Arquivo não encontrado: ", arquivo_lido, ". Rode R/01_ler.R primeiro.")
}

inspecoes <- readRDS(arquivo_lido) %>%
  clean_names()

# O funil registra quantas linhas existem a cada etapa. É a prova
# de que nenhuma linha sumiu sem explicação.
funil <- tibble(etapa = "Linhas lidas", linhas = nrow(inspecoes))

# ---- 2. Tipos -------------------------------------------------
# Uma conversão que falha não dá erro: devolve NA em silêncio.
# Por isso cada coluna convertida é conferida: se havia texto e
# o resultado é NA, apareceu um formato que o código não conhece
# (ex.: latitude com vírgula decimal, "41,88").
falhas <- function(texto, convertido) sum(!is.na(texto) & is.na(convertido))

# suppressWarnings: o aviso de "NAs introduzidos" seria redundante,
# porque a checagem logo abaixo conta exatamente essas falhas.
id_num  <- suppressWarnings(as.integer(inspecoes$inspection_id))
data    <- mdy(inspecoes$inspection_date, quiet = TRUE)
lat     <- suppressWarnings(as.numeric(inspecoes$latitude))
lon     <- suppressWarnings(as.numeric(inspecoes$longitude))

checagem <- c(
  inspection_id   = falhas(inspecoes$inspection_id,   id_num),
  inspection_date = falhas(inspecoes$inspection_date, data),
  latitude        = falhas(inspecoes$latitude,        lat),
  longitude       = falhas(inspecoes$longitude,       lon)
)

if (any(checagem > 0)) {
  stop("Conversão falhou em: ",
       paste(names(checagem)[checagem > 0], checagem[checagem > 0],
             sep = " = ", collapse = "; "))
}

# O ID vira inteiro porque a D4 fica com "o menor ID": como texto,
# "999" > "1000", já que a comparação é feita caractere a caractere.
# O CEP (zip) continua texto: ele nunca entra em conta, e como texto
# não corre o risco de perder zeros à esquerda.
# A coluna location sai: ela repete latitude e longitude em texto.
inspecoes <- inspecoes %>%
  mutate(
    inspection_id = id_num,
    data_inspecao = data,
    latitude      = lat,
    longitude     = lon
  ) %>%
  select(-inspection_date, -location)

rm(id_num, data, lat, lon)

# ---- 3. Padronizar texto e travar categorias ------------------
# A mesma padronização do 02a_criar_mapas.R. Se fossem diferentes,
# o join da D5 não encontraria os valores nos mapas.
inspecoes <- inspecoes %>%
  mutate(
    facility_type   = str_to_upper(str_squish(facility_type)),
    inspection_type = str_to_upper(str_squish(inspection_type))
  )

# results e risk já vêm limpos. Em vez de padronizar, o script trava:
# se o portal criar uma categoria nova, ele para em vez de classificar
# errado. (%in% trata NA como valor: NA %in% c(NA) é TRUE.)
resultados_validos <- c("Pass", "Pass w/ Conditions", "Fail",
                        "Out of Business", "No Entry", "Not Ready",
                        "Business Not Located")
riscos_validos <- c("Risk 1 (High)", "Risk 2 (Medium)", "Risk 3 (Low)",
                    "All", NA)

stopifnot(
  "results tem categoria nova; revise D2/D3" =
    all(inspecoes$results %in% resultados_validos),
  "risk tem categoria nova; revise D5" =
    all(inspecoes$risk %in% riscos_validos)
)

# ---- 4. D4: cópias exatas — ver notas/decisoes.md -------------
# Cópia exata = todas as colunas iguais, exceto o inspection_id.
# O distinct() fica com a PRIMEIRA linha de cada grupo; ordenar pelo
# ID antes garante que a primeira seja a de menor ID, como a D4 manda.
n_antes <- nrow(inspecoes)

inspecoes <- inspecoes %>%
  arrange(inspection_id) %>%
  distinct(across(-inspection_id), .keep_all = TRUE)

n_copias <- n_antes - nrow(inspecoes)

funil <- funil %>%
  add_row(etapa = "Após remover cópias exatas (D4)", linhas = nrow(inspecoes))

# ---- 5. D1: período — ver notas/decisoes.md -------------------
# data_corte vem dos próprios dados, não da data do sistema: é o
# último dia do mês anterior ao mês da inspeção mais recente.
# Assim o mês incompleto do download fica sempre de fora.
inicio_janela <- as.Date("2018-07-01")
data_corte    <- floor_date(max(inspecoes$data_inspecao), "month") - days(1)

inspecoes <- inspecoes %>%
  mutate(
    periodo        = if_else(data_inspecao < inicio_janela, "pre_2018", "pos_2018"),
    mes_incompleto = data_inspecao > data_corte,
    dentro_janela  = periodo == "pos_2018" & !mes_incompleto
  )

# ---- 6. D2: denominador — ver notas/decisoes.md ---------------
# Só Pass, Pass w/ Conditions e Fail avaliaram condições sanitárias.
# As demais visitas ficam na base, marcadas, para a análise operacional.
inspecoes <- inspecoes %>%
  rename(resultado = results) %>%
  mutate(avaliou_condicoes = resultado %in% c("Pass", "Pass w/ Conditions", "Fail"))

# ---- 7. D3: desfechos — ver notas/decisoes.md -----------------
# reprovou: desfecho principal (PwC conta como aprovado).
# nao_conforme: desfecho secundário (PwC conta como problema).
# Os dois são NA quando a inspeção não avaliou nada.
inspecoes <- inspecoes %>%
  mutate(
    reprovou = case_when(
      !avaliou_condicoes   ~ NA_integer_,
      resultado == "Fail"  ~ 1L,
      TRUE                 ~ 0L
    ),
    nao_conforme = case_when(
      !avaliou_condicoes                               ~ NA_integer_,
      resultado %in% c("Fail", "Pass w/ Conditions")   ~ 1L,
      TRUE                                             ~ 0L
    )
  )

# ---- 8. D4: estabelecimento — ver notas/decisoes.md -----------
# Licença vazia ou "0" não identifica ninguém: estab_id fica NA, e a
# linha sai só das análises por estabelecimento.
inspecoes <- inspecoes %>%
  mutate(estab_id = if_else(is.na(license_number) | license_number == "0",
                            NA_character_, license_number))

# Licença com mais de um endereço: continua sendo a chave, mas fica
# marcada para a análise de sensibilidade. NA quando não há estab_id
# ("não se aplica"). mutate() e não summarise(): o resultado volta
# para cada linha, em vez de gerar uma tabela por licença.
inspecoes <- inspecoes %>%
  group_by(estab_id) %>%
  mutate(licenca_multi_endereco = if_else(
    is.na(estab_id), NA, n_distinct(address, na.rm = TRUE) > 1
  )) %>%
  ungroup()

# Possível duplicata: mesma licença, data, tipo de inspeção e resultado,
# mas com conteúdo diferente (as cópias exatas já saíram na seção 4).
# Fica marcada, não removida: pode ser um registro repetido ou vários
# pontos inspecionados sob a mesma licença.
inspecoes <- inspecoes %>%
  group_by(estab_id, data_inspecao, inspection_type, resultado) %>%
  mutate(possivel_duplicata = !is.na(estab_id) & n() > 1) %>%
  ungroup()

# ---- 9. D5: agrupamentos — ver notas/decisoes.md --------------
# Os grupos vêm dos mapas revisados à mão, não de regras no código.
ler_mapa <- function(arquivo) {
  if (!file.exists(arquivo)) {
    stop("Mapa não encontrado: ", arquivo, ". Rode R/02a_criar_mapas.R.")
  }
  read_csv(arquivo, col_types = cols(.default = col_character()), na = "") %>%
    select(valor_original, grupo)
}

mapa_estab <- ler_mapa("notas/mapa_facility_type.csv")
mapa_tipo  <- ler_mapa("notas/mapa_inspection_type.csv")

# Análise viva: um download novo pode trazer grafias que o mapa não
# conhece. Elas vão para "Outros", mas o script avisa quantas são.
sem_mapa_estab <- sum(!is.na(inspecoes$facility_type) &
                        !inspecoes$facility_type %in% mapa_estab$valor_original)
sem_mapa_tipo  <- sum(!is.na(inspecoes$inspection_type) &
                        !inspecoes$inspection_type %in% mapa_tipo$valor_original)

n_antes_join <- nrow(inspecoes)

# relationship = "many-to-one": muitas inspeções para cada linha do
# mapa. Se o mapa tivesse um valor repetido, o join duplicaria
# inspeções; com esse argumento, o dplyr para com erro.
inspecoes <- inspecoes %>%
  left_join(rename(mapa_estab, grupo_estabelecimento = grupo),
            by = c("facility_type" = "valor_original"),
            relationship = "many-to-one") %>%
  left_join(rename(mapa_tipo, tipo_inspecao = grupo),
            by = c("inspection_type" = "valor_original"),
            relationship = "many-to-one")

stopifnot("o join com os mapas mudou o número de linhas" =
            nrow(inspecoes) == n_antes_join)

# Vazio vira "Desconhecido" de forma explícita, sem depender de como
# o join trata NA. Valor fora do mapa vira "Outros".
inspecoes <- inspecoes %>%
  mutate(
    grupo_estabelecimento = case_when(
      is.na(facility_type)          ~ "Desconhecido",
      is.na(grupo_estabelecimento)  ~ "Outros",
      TRUE                          ~ grupo_estabelecimento
    ),
    tipo_inspecao = case_when(
      is.na(inspection_type)  ~ "Desconhecido",
      is.na(tipo_inspecao)    ~ "Outros",
      TRUE                    ~ tipo_inspecao
    ),
    # SFP é a sigla de Suspected Food Poisoning.
    suspeita_intoxicacao = coalesce(
      str_detect(inspection_type, "FOOD POISONING|\\bSFP\\b"), FALSE
    ),
    risco = case_when(
      risk == "Risk 1 (High)"    ~ "Alto",
      risk == "Risk 2 (Medium)"  ~ "Médio",
      risk == "Risk 3 (Low)"     ~ "Baixo",
      TRUE                       ~ "Desconhecido"   # "All" e vazio
    )
  )

# ---- 10. D7: violações — ver notas/decisoes.md ----------------
# Conclusiva sem texto = 0 violações. Não conclusiva = NA, porque
# nada foi avaliado.
# n_violacoes conta ITENS DISTINTOS do catálogo. As violações vêm
# separadas por " | " e cada uma começa com "número. ". O mesmo número
# pode aparecer mais de uma vez na mesma inspeção (ex.: duas
# observações no item 55); ele conta uma vez só. Contar observações
# dependeria do jeito de registrar, que muda ao longo do tempo.
contar_itens <- function(texto) {
  pecas <- str_split(texto, fixed(" | "))
  vapply(pecas, function(p) n_distinct(str_extract(p, "^\\d+")), integer(1))
}

inspecoes <- inspecoes %>%
  mutate(
    n_violacoes = case_when(
      !avaliou_condicoes  ~ NA_integer_,
      is.na(violations)   ~ 0L,
      TRUE                ~ contar_itens(violations)
    ),
    fail_sem_violacao = resultado == "Fail" & is.na(violations)
  )

# ---- 11. Verificações -----------------------------------------
# Regras que precisam valer sempre. Se alguma falhar, o script para
# e diz qual. Elas provam que a limpeza fez o que o documento manda.
grupos_validos <- c(unique(na.omit(mapa_estab$grupo)), "Outros", "Desconhecido")
tipos_validos  <- c(unique(na.omit(mapa_tipo$grupo)),  "Outros", "Desconhecido")

stopifnot(
  "inspection_id repetido" =
    !anyDuplicated(inspecoes$inspection_id),
  "linhas sumiram fora da remoção de cópias exatas" =
    nrow(inspecoes) == funil$linhas[1] - n_copias,
  "data_inspecao com NA" =
    !anyNA(inspecoes$data_inspecao),
  "dentro_janela fora do pós-2018" =
    all(!inspecoes$dentro_janela | inspecoes$periodo == "pos_2018"),
  "reprovou não é NA exatamente nas não conclusivas" =
    all(is.na(inspecoes$reprovou) == !inspecoes$avaliou_condicoes),
  "nao_conforme não é NA exatamente nas não conclusivas" =
    all(is.na(inspecoes$nao_conforme) == !inspecoes$avaliou_condicoes),
  "n_violacoes não é NA exatamente nas não conclusivas" =
    all(is.na(inspecoes$n_violacoes) == !inspecoes$avaliou_condicoes),
  "estab_id incoerente com a licença" =
    all(is.na(inspecoes$estab_id) ==
          (is.na(inspecoes$license_number) | inspecoes$license_number == "0")),
  "grupo_estabelecimento fora da D5" =
    all(inspecoes$grupo_estabelecimento %in% grupos_validos),
  "tipo_inspecao fora da D5" =
    all(inspecoes$tipo_inspecao %in% tipos_validos)
)

# ---- 12. Funil e salvar ---------------------------------------
# As três últimas linhas do funil não são remoções: são os
# subconjuntos que as análises vão usar, registrados para conferência
# com os números de referência do decisoes.md.
funil <- funil %>%
  add_row(etapa = "Dentro da janela (D1)",
          linhas = sum(inspecoes$dentro_janela)) %>%
  add_row(etapa = "Conclusivas na janela (D2)",
          linhas = sum(inspecoes$dentro_janela & inspecoes$avaliou_condicoes)) %>%
  add_row(etapa = "Rotina conclusiva na janela (D9)",
          linhas = sum(inspecoes$dentro_janela & inspecoes$avaliou_condicoes &
                         inspecoes$tipo_inspecao == "Rotina"))

# Ordem das colunas: identificação, estabelecimento, inspeção,
# resultado, violações e marcações de qualidade.
inspecoes <- inspecoes %>%
  select(
    inspection_id, estab_id, license_number, dba_name, aka_name,
    address, city, state, zip, latitude, longitude,
    facility_type, grupo_estabelecimento, risk, risco,
    data_inspecao, periodo, mes_incompleto, dentro_janela,
    inspection_type, tipo_inspecao, suspeita_intoxicacao,
    resultado, avaliou_condicoes, reprovou, nao_conforme,
    violations, n_violacoes, fail_sem_violacao,
    licenca_multi_endereco, possivel_duplicata
  )

dir.create("dados/processados", recursive = TRUE, showWarnings = FALSE)
saveRDS(inspecoes, "dados/processados/inspecoes_limpas.rds")
write_csv(funil, "notas/funil_limpeza.csv")

# ---- 13. Resumo -----------------------------------------------
message("Data de corte (D1): ", format(data_corte, "%d/%m/%Y"))
for (i in seq_len(nrow(funil))) {
  message(funil$etapa[i], ": ", num(funil$linhas[i]))
}
message("Possíveis duplicatas marcadas (D4): ", num(sum(inspecoes$possivel_duplicata)))
message("Valores fora dos mapas (vão para 'Outros'): ",
        num(sem_mapa_estab), " linhas em facility_type, ",
        num(sem_mapa_tipo), " em inspection_type")
message("Salvo em: dados/processados/inspecoes_limpas.rds e notas/funil_limpeza.csv")
