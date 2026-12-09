# =============================================================
# 03_separar_violacoes.R
# Objetivo: transformar o texto de violations em uma tabela longa,
#           com uma linha por violação registrada: número, descrição
#           e comentário do fiscal.
#           Só o pós-07/2018 (D1: o catálogo de violações mudou) e só
#           as inspeções conclusivas (D7: nas demais nada foi avaliado).
#           Este script não calcula nenhuma taxa.
# Entrada:  dados/processados/inspecoes_limpas.rds
# Saída:    dados/processados/violacoes.rds
#           notas/funil_violacoes.csv (linhas em cada etapa)
# Rodar:    depois do 02_limpar.R
# Ligação:  violacoes.inspection_id -> inspecoes_limpas.inspection_id.
#           As análises filtram a janela (dentro_janela) pelo join,
#           como em qualquer outra análise.
# =============================================================

# ---- 0. Pacotes -----------------------------------------------
library(dplyr)
library(stringr)
library(tidyr)
library(readr)

# Formata números para as mensagens (ex.: 504.556).
num <- function(x) format(x, big.mark = ".", decimal.mark = ",")

# ---- 1. Ler ---------------------------------------------------
arquivo_limpo <- "dados/processados/inspecoes_limpas.rds"

if (!file.exists(arquivo_limpo)) {
  stop("Arquivo não encontrado: ", arquivo_limpo, ". Rode R/02_limpar.R primeiro.")
}

inspecoes <- readRDS(arquivo_limpo)

# ---- 2. Selecionar as inspeções — D1 e D7 ---------------------
# D1: antes de 07/2018 o mesmo número de violação tinha outro
# significado (o 34 era "Floors" e virou "Plant food properly cooked").
# Misturar os dois catálogos numa tabela só daria códigos ambíguos.
pos_2018 <- inspecoes %>%
  filter(periodo == "pos_2018")

# D7: inspeção não conclusiva não avaliou condições, então não entra,
# mesmo quando traz texto. O texto continua na base limpa.
conclusivas <- pos_2018 %>%
  filter(avaliou_condicoes)

nao_conclusivas_com_texto <- sum(!pos_2018$avaliou_condicoes &
                                   !is.na(pos_2018$violations))

# Conclusiva sem texto tem 0 violações (D7): não gera nenhuma linha.
com_texto <- conclusivas %>%
  filter(!is.na(violations))

funil <- tibble(
  etapa  = c("Inspeções pós-07/2018 (D1)",
             "Conclusivas (D7)",
             "Conclusivas com violação registrada"),
  linhas = c(nrow(pos_2018), nrow(conclusivas), nrow(com_texto))
)

# ---- 3. Uma linha por violação --------------------------------
# As violações vêm separadas por " | ". separate_longer_delim() faz
# de cada pedaço uma linha, repetindo o inspection_id.
# ordem = posição da violação dentro da inspeção (1, 2, 3...). Ela
# é necessária porque o número não identifica a linha: o mesmo
# número pode aparecer mais de uma vez na mesma inspeção, com
# observações diferentes (ex.: duas observações no item 55).
# Assim, inspection_id + ordem é a chave da tabela.
# str_trim(): parte das violações termina com espaços sobrando.
violacoes <- com_texto %>%
  select(inspection_id, texto = violations) %>%
  separate_longer_delim(texto, delim = " | ") %>%
  group_by(inspection_id) %>%
  mutate(ordem = row_number()) %>%
  ungroup() %>%
  mutate(texto = str_trim(texto))

# ---- 4. Separar número, descrição e comentário ----------------
# Formato de cada violação:
#   "38. INSECTS, RODENTS, & ANIMALS NOT PRESENT - Comments: OBSERVED..."
#    nº  descrição do catálogo                              comentário
#
# Passo 1: cortar em " - Comments:". O comentário é opcional: quando
# falta, too_few = "align_start" deixa comentario = NA em vez de dar
# erro. too_many = "merge" protege o caso de um comentário que
# contenha " - Comments:" de novo: o resto fica junto no comentário.
# Passo 2: separar o número da descrição. O padrão precisa casar o
# texto inteiro; se alguma violação vier em outro formato, o tidyr
# para com erro e mostra a linha, em vez de gerar NA em silêncio.
violacoes <- violacoes %>%
  separate_wider_delim(texto, delim = " - Comments:",
                       names = c("item", "comentario"),
                       too_few = "align_start", too_many = "merge") %>%
  separate_wider_regex(item,
                       patterns = c(numero = "\\d+", "\\. ", descricao = ".+")) %>%
  mutate(
    numero     = as.integer(numero),
    comentario = na_if(str_trim(comentario), "")
  ) %>%
  select(inspection_id, ordem, numero, descricao, comentario)

# ---- 5. Verificações ------------------------------------------
# O catálogo de 07/2018 vai de 1 a 64, e cada número tem uma única
# descrição. Se o portal mudar o catálogo de novo (análise viva),
# o script para em vez de misturar códigos.
catalogo <- violacoes %>%
  distinct(numero, descricao)

stopifnot(
  # n_violacoes (02_limpar.R) conta itens distintos: tem que bater com
  # os pares inspeção + número desta tabela.
  "itens distintos diferem da soma de n_violacoes do 02_limpar.R" =
    nrow(distinct(violacoes, inspection_id, numero)) == sum(conclusivas$n_violacoes),
  "inspection_id + ordem repetido" =
    nrow(distinct(violacoes, inspection_id, ordem)) == nrow(violacoes),
  "inspeções com violação não batem com as de texto preenchido" =
    n_distinct(violacoes$inspection_id) == nrow(com_texto),
  "número fora do catálogo de 07/2018 (1 a 64)" =
    all(between(violacoes$numero, 1, 64)),
  "um número tem mais de uma descrição: o catálogo mudou" =
    !anyDuplicated(catalogo$numero)
)

# ---- 6. Funil e salvar ----------------------------------------
funil <- funil %>%
  add_row(etapa = "Violações registradas (linhas da tabela)",
          linhas = nrow(violacoes)) %>%
  add_row(etapa = "Itens distintos (soma de n_violacoes)",
          linhas = sum(conclusivas$n_violacoes))

dir.create("dados/processados", recursive = TRUE, showWarnings = FALSE)
saveRDS(violacoes, "dados/processados/violacoes.rds")
write_csv(funil, "notas/funil_violacoes.csv")

# ---- 7. Resumo ------------------------------------------------
# Inspeções em que algum número aparece mais de uma vez.
repetem_numero <- violacoes %>%
  count(inspection_id, numero) %>%
  filter(n > 1) %>%
  distinct(inspection_id) %>%
  nrow()

for (i in seq_len(nrow(funil))) {
  message(funil$etapa[i], ": ", num(funil$linhas[i]))
}
message("Não conclusivas com texto, fora da tabela (D7): ",
        num(nao_conclusivas_com_texto))
message("Números distintos no catálogo: ", nrow(catalogo))
message("Violações sem comentário do fiscal: ", num(sum(is.na(violacoes$comentario))))
message("Inspeções com o mesmo número mais de uma vez: ", num(repetem_numero))
message("Salvo em: dados/processados/violacoes.rds e notas/funil_violacoes.csv")
