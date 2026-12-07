# =============================================================
# 02a_criar_mapas.R
# Objetivo: gerar as tabelas de correspondência da D5
#           (notas/decisoes.md): grafia original -> grupo.
#           Fluxo: (1) o script cria um rascunho de cada mapa;
#           (2) o mapa é revisado à mão e versionado no Git;
#           (3) nas rodadas seguintes, o script não mexe no mapa,
#           só o valida contra os dados atuais.
#           O 02_limpar.R aplica os mapas com um join.
# Entrada:  dados/processados/inspecoes_lidas.rds
# Saída:    notas/mapa_inspection_type.csv
#           (valor_original, grupo, n)
#           notas/mapa_facility_type.csv
#           (valor_original, n, pct_acumulado, sugestao, grupo)
# Rodar:    depois do 01_ler.R e antes do 02_limpar.R, sempre que
#           houver um download novo (para detectar grafias novas).
#           Nunca sobrescreve um mapa existente: para refazer,
#           apague o CSV e registre o motivo no Histórico de
#           mudanças do decisoes.md.
# Observação: a coluna n reflete a versão dos dados usada na
#           criação. Ela serve só para orientar a revisão; o
#           02_limpar.R não a utiliza. No mapa de estabelecimentos,
#           a coluna sugestao guarda o rascunho automático: comparar
#           sugestao com grupo mostra o que a revisão manual mudou.
# =============================================================

# ---- 1. Pacotes -----------------------------------------------
library(dplyr)
library(stringr)
library(readr)
library(janitor)

# ---- 2. Ler e padronizar ---------------------------------------
arquivo_lido <- "dados/processados/inspecoes_lidas.rds"

if (!file.exists(arquivo_lido)) {
  stop("Arquivo não encontrado: ", arquivo_lido, ". Rode R/01_ler.R primeiro.")
}

# A mesma padronização que o 02_limpar.R vai usar. Se as duas
# fossem diferentes, o join não encontraria os valores do mapa.
inspecoes <- readRDS(arquivo_lido) %>%
  clean_names() %>%
  mutate(
    facility_type   = str_to_upper(str_squish(facility_type)),
    inspection_type = str_to_upper(str_squish(inspection_type))
  )

# Conta as linhas de cada valor, do mais frequente ao menos frequente.
# O desempate por valor_original deixa a ordem igual em toda rodada.
# O vazio (NA) também é contado, para que o percentual acumulado
# bata com o inventário.
contar_valores <- function(dados, coluna) {
  dados %>%
    count({{ coluna }}, name = "n") %>%
    rename(valor_original = {{ coluna }}) %>%
    arrange(desc(n), valor_original) %>%
    mutate(pct_acumulado = round(100 * cumsum(n) / sum(n), 2))
}

# Quantos valores, do mais frequente para o menos, são precisos
# para chegar a 95% das inspeções.
valores_para_95 <- function(contagem) {
  which(contagem$pct_acumulado >= 95)[1]
}

# ---- 3. Mapa do tipo de inspeção (D5) --------------------------
# As regras seguem a ordem da D5, e a primeira que casar define o
# grupo. A reinspeção vem antes da rotina: "CANVASS RE-INSPECTION"
# é reinspeção, não rotina. "RE-?INSP" pega tanto "RE-INSPECTION"
# quanto "REINSPECTION".
contagem_tipo <- contar_valores(inspecoes, inspection_type)

mapa_tipo <- contagem_tipo %>%
  mutate(grupo = case_when(
    is.na(valor_original)                               ~ "Desconhecido",
    str_detect(valor_original, "RE-?INSP")              ~ "Reinspeção",
    str_detect(valor_original, "CANVASS")               ~ "Rotina",
    str_detect(valor_original, "COMPLAINT|FOOD POISONING") ~ "Reclamação",
    str_detect(valor_original, "LICENSE")               ~ "Licença",
    TRUE                                                ~ "Outros"
  )) %>%
  select(valor_original, grupo, n)

# ---- 4. Mapa do tipo de estabelecimento (D5) -------------------
# A sugestão usa só o nome do valor, comparado com as palavras dos
# exemplos da tabela da D5. Ela vale para todos os valores, e não
# só para os que somam 95%: Bar, Móvel e Loja de conveniência não
# têm nenhum valor entre os 95%, e mesmo assim a D5 os define
# (TAVERN, MOBILE FOOD DISPENSER, GAS STATION...).
# Nenhum critério usa resultado de inspeção.
padroes_estab <- c(
  "Restaurante"                      = "RESTAURANT",
  "Mercado"                          = "GROCERY|SUPERMARKET",
  "Escola"                           = "SCHOOL",
  "Creche"                           = "DAY ?CARE|CHILDREN'?S SERVICES",
  "Padaria"                          = "BAKERY",
  "Saúde e longa permanência"        = "HOSPITAL|LONG TERM CARE|NURSING HOME",
  "Bar"                              = "TAVERN|\\bBAR\\b",
  "Loja de conveniência"             = "GAS STATION|CONVENIENCE",
  "Catering e cozinha compartilhada" = "CATERING|SHARED KITCHEN",
  "Móvel"                            = "MOBILE|FOOD TRUCK"
)

# Um valor que combina com mais de um grupo (ex.: "GROCERY/RESTAURANT")
# não é decidido pelo código: fica marcado para revisão manual.
sugerir_grupo <- function(valor) {
  if (is.na(valor)) return("Desconhecido")
  grupos <- names(padroes_estab)[str_detect(valor, padroes_estab)]
  if (length(grupos) == 0) return("Outros")
  if (length(grupos) == 1) return(grupos)
  paste("Revisar:", paste(grupos, collapse = " | "))
}

contagem_estab <- contar_valores(inspecoes, facility_type)

# A coluna grupo fica vazia de propósito: ela é preenchida à mão,
# depois de conferir a sugestão. No 02_limpar.R, valor com grupo
# vazio ou ausente do mapa vai para "Outros".
mapa_estab <- contagem_estab %>%
  mutate(
    sugestao = vapply(valor_original, sugerir_grupo, character(1),
                      USE.NAMES = FALSE),
    grupo    = NA_character_
  ) %>%
  select(valor_original, n, pct_acumulado, sugestao, grupo)

# ---- 5. Salvar sem sobrescrever --------------------------------
# Mesma lógica do 00_baixar.R: se o arquivo já existe, ele pode
# conter a revisão manual, e regravá-lo apagaria esse trabalho.
salvar_se_novo <- function(mapa, arquivo) {
  if (file.exists(arquivo)) {
    message("Já existe, não vou sobrescrever: ", arquivo)
  } else {
    write_csv(mapa, arquivo, na = "")
    message("Criado: ", arquivo)
  }
}

salvar_se_novo(mapa_tipo,  "notas/mapa_inspection_type.csv")
salvar_se_novo(mapa_estab, "notas/mapa_facility_type.csv")

# ---- 6. Validar os mapas salvos --------------------------------
# Valida o arquivo que está no disco (o revisado), e não o rascunho
# gerado acima. Erros de estrutura param o script; grafias novas
# só geram aviso, porque o 02_limpar.R as manda para "Outros".
grupos_tipo  <- c("Rotina", "Reclamação", "Reinspeção", "Licença",
                  "Outros", "Desconhecido")
grupos_estab <- c(names(padroes_estab), "Outros", "Desconhecido")

validar_mapa <- function(arquivo, grupos_validos, contagem_atual) {
  # Tudo como texto e só "" como vazio: assim a linha do valor
  # vazio volta como NA, igual ao dado.
  mapa <- read_csv(arquivo, col_types = cols(.default = col_character()),
                   na = "")
  nome <- basename(arquivo)

  if (!all(c("valor_original", "grupo", "n") %in% names(mapa))) {
    stop(nome, ": faltam as colunas valor_original, grupo ou n.")
  }
  if (anyDuplicated(mapa$valor_original) > 0) {
    stop(nome, ": há valor_original repetido; o join duplicaria linhas.")
  }
  invalidos <- setdiff(na.omit(mapa$grupo), grupos_validos)
  if (length(invalidos) > 0) {
    stop(nome, ": grupo que não existe na D5: ",
         paste(invalidos, collapse = ", "))
  }

  sem_grupo <- sum(is.na(mapa$grupo))
  if (sem_grupo > 0) {
    message(nome, ": ", sem_grupo, " valores sem grupo. ",
            "Revise o mapa antes de rodar o 02_limpar.R.")
  }

  # Análise viva: um download novo pode trazer grafias que o mapa
  # ainda não conhece.
  novos <- contagem_atual %>%
    filter(!valor_original %in% mapa$valor_original)
  if (nrow(novos) > 0) {
    message(nome, ": ", nrow(novos), " valores dos dados atuais (",
            sum(novos$n), " linhas) não estão no mapa e vão para ",
            "'Outros' no 02. Exemplos: ",
            paste(head(novos$valor_original, 5), collapse = "; "))
  }

  if (sem_grupo == 0 && nrow(novos) == 0) {
    message(nome, ": ok, ", nrow(mapa), " valores, todos com grupo da D5.")
  }
}

validar_mapa("notas/mapa_inspection_type.csv", grupos_tipo,  contagem_tipo)
validar_mapa("notas/mapa_facility_type.csv",   grupos_estab, contagem_estab)

# ---- 7. Resumo -------------------------------------------------
message("Tipo de inspeção: ", nrow(contagem_tipo), " valores distintos; ",
        valores_para_95(contagem_tipo), " cobrem 95% das inspeções.")
message("Tipo de estabelecimento: ", nrow(contagem_estab), " valores distintos; ",
        valores_para_95(contagem_estab), " cobrem 95% das inspeções ",
        "(o vazio conta como um valor).")
