# =============================================================
# tema_graficos.R
# Objetivo: aparência única para todos os gráficos do projeto.
#           Paleta com papel fixo, tema, números no formato
#           brasileiro, marcas ligadas às decisões e o gráfico
#           padrão da saída de taxa_com_ic() (D10).
# Uso:      no chunk de setup de cada análise:
#             source("R/tema_graficos.R")
#             theme_set(theme_projeto())
# Regra:    este arquivo só DEFINE objetos. Ele não muda o tema
#           ativo sozinho: quem ativa é a análise, à vista do leitor.
# =============================================================

library(ggplot2)

# ---- 1. Paleta ------------------------------------------------
# Cores da paleta Okabe-Ito, feita para ser distinguível por
# pessoas com daltonismo. Cada cor tem um PAPEL fixo: o Fail é
# sempre vermelhão, em qualquer gráfico.
#
# Conferência (diferença de cor em OKLab x100; alvo >= 8 com
# daltonismo e >= 15 em visão normal; contraste com o branco):
# - Pass x PwC x Fail: menor diferença 15,6 (normal), 11,4
#   (protanopia), 11,0 (deuteranopia), 14,8 (tritanopia).
#   O laranja do PwC tem contraste baixo com o branco (2,25:1,
#   abaixo de 3:1). Escurecê-lo o confundiria com o Fail na
#   deuteranopia (diferença 0,9). Por isso: gráfico com as cores
#   de resultado sempre leva legenda ou rótulo com o nome.
# - destaque x referência: 17,2 (normal) e no mínimo 16,1 com
#   daltonismo; contrastes 5,2:1 e 8,5:1.

cor_destaque   <- "#0072B2"   # azul: série ou grupo principal
cor_referencia <- "#4D4D4D"   # cinza escuro: grupo de referência, linha do zero
cor_contexto   <- "#D9D9D9"   # cinza claro: só fundo (faixa da pandemia), nunca dado
cor_texto_sec  <- "#595959"   # texto secundário (notas, legenda da fonte)

cores_resultado <- c(
  "Pass"                 = "#009E73",   # verde-azulado
  "Pass w/ Conditions"   = "#E69F00",   # laranja
  "Fail"                 = "#D55E00"    # vermelhão
)

scale_fill_resultado <- function(...) {
  scale_fill_manual(values = cores_resultado, name = NULL, ...)
}

scale_colour_resultado <- function(...) {
  scale_colour_manual(values = cores_resultado, name = NULL, ...)
}

# Mapas (D8): viridis, que muda de claridade de forma uniforme e
# continua legível em preto e branco. direction = -1 deixa as taxas
# mais altas mais escuras, mais visíveis sobre o fundo claro.
scale_fill_mapa <- function(...) {
  scale_fill_viridis_c(direction = -1,
                       labels = function(x) rotulo_pct(x, casas = NULL), ...)
}

# ---- 2. Tema --------------------------------------------------
theme_projeto <- function(base_size = 11) {
  theme_minimal(base_size = base_size) +
    theme(
      panel.grid.minor      = element_blank(),
      panel.grid.major      = element_line(colour = "grey90", linewidth = 0.3),
      plot.title.position   = "plot",     # título alinhado ao gráfico inteiro
      plot.caption.position = "plot",
      plot.title            = element_text(face = "bold"),
      plot.subtitle         = element_text(colour = cor_texto_sec),
      plot.caption          = element_text(colour = cor_texto_sec,
                                           size = rel(0.8), hjust = 0),
      axis.title            = element_text(colour = cor_texto_sec),
      legend.position       = "top",
      legend.justification  = "left"
    )
}

# ---- 3. Números no formato brasileiro -------------------------
# casas = número de casas decimais; casas = NULL deixa o scales
# escolher (útil em eixos, onde os valores variam).
# Os valores de porcentagem chegam JÁ em %, como a taxa_com_ic()
# entrega (taxa_pct = 21.9). Por isso não se usa label_percent(),
# que multiplicaria por 100 de novo.

precisao <- function(casas) if (is.null(casas)) NULL else 10^-casas

rotulo_num <- function(x, casas = 0) {
  scales::number(x, accuracy = precisao(casas),
                 big.mark = ".", decimal.mark = ",")
}

rotulo_pct <- function(x, casas = 1) {
  scales::number(x, accuracy = precisao(casas), suffix = "%",
                 big.mark = ".", decimal.mark = ",")
}

# Diferenças sempre com sinal (D10: a direção tem de ser explícita).
# sufixo = "" serve para os limites do IC numa tabela, onde repetir
# "p.p." três vezes na mesma célula só polui.
rotulo_pp <- function(x, casas = 1, sufixo = " p.p.") {
  scales::number(x, accuracy = precisao(casas), suffix = sufixo,
                 big.mark = ".", decimal.mark = ",",
                 style_positive = "plus", style_negative = "minus")
}

# Meses por vetor fixo, sem Sys.setlocale(): o nome do locale muda
# entre sistemas e o relatório sairia em inglês em outra máquina.
meses_pt <- c("jan", "fev", "mar", "abr", "mai", "jun",
              "jul", "ago", "set", "out", "nov", "dez")

rotulo_mes_ano <- function(x) {
  ifelse(is.na(x), NA_character_,
         paste0(meses_pt[as.integer(format(x, "%m"))], "/", format(x, "%Y")))
}

# ---- 4. Marcas ligadas às decisões ----------------------------
# Pandemia (D1): o mesmo intervalo da análise de sensibilidade.
inicio_pandemia <- as.Date("2020-03-01")
fim_pandemia    <- as.Date("2021-06-30")

# Para séries com eixo x em datas (classe Date). Uso: grafico + faixa_pandemia()
faixa_pandemia <- function() {
  list(
    annotate("rect", xmin = inicio_pandemia, xmax = fim_pandemia,
             ymin = -Inf, ymax = Inf, fill = cor_contexto, alpha = 0.6),
    annotate("text", x = inicio_pandemia, y = Inf, label = " pandemia",
             hjust = 0, vjust = 1.5, size = 3, colour = cor_texto_sec)
  )
}

# A data de corte vem dos dados (D1), então a fonte se atualiza a
# cada download. Uso: labs(caption = legenda_fonte(data_corte))
legenda_fonte <- function(data_corte) {
  paste0("Fonte: City of Chicago, Food Inspections (4ijn-s7e5). ",
         "Dados até ", format(data_corte, "%d/%m/%Y"), ".")
}

# ---- 5. grafico_taxas() ---------------------------------------
# Gráfico padrão da saída de taxa_com_ic(): um ponto com o IC de
# 95% por grupo. Ponto e intervalo, e não barras: o que importa é
# onde está a taxa e quão incerta ela é, não uma área a partir do
# zero; e uma barra com "bigode" esconde metade do IC.
#
# Argumentos:
#   tabela  saída de taxa_com_ic(); a 1ª coluna é o grupo
#   tipo    "taxa" (padrão) ou "diferenca" (exige que a tabela
#           tenha sido feita com 'referencia')
#   ordenar TRUE (padrão): grupos ordenados pelo valor. FALSE: mantém
#           a ordem das linhas da tabela, a 1ª no topo; serve para
#           grupos com ordem natural (ano, mês, Alto/Médio/Baixo).
#           Para essa ordem chegar à tabela, a coluna do grupo deve
#           ser um fator com os níveis na ordem certa.
#
# Regras de desenho:
# - com ordenar = TRUE, o maior valor fica no topo;
# - o rótulo do grupo traz o n ("Escola (n = 6.709)");
# - grupos com "n insuficiente" aparecem embaixo, sem ponto, só com
#   a nota (D10: o leitor vê que o grupo existe, mas não vê taxa);
# - em "diferenca", linha vertical no zero; a referência fica em
#   cinza escuro, no zero, sem intervalo.
#
# Devolve um ggplot; título e fonte entram depois, com labs().

grafico_taxas <- function(tabela, tipo = c("taxa", "diferenca"), ordenar = TRUE) {
  tipo <- match.arg(tipo)
  if (tipo == "diferenca" && !"dif_pp" %in% names(tabela)) {
    stop("A tabela não tem diferenças: rode taxa_com_ic() com 'referencia'.")
  }

  taxa <- tipo == "taxa"
  d <- data.frame(
    grupo = as.character(tabela[[1]]),
    n     = tabela$n,
    nota  = tabela$nota,
    valor = if (taxa) tabela$taxa_pct   else tabela$dif_pp,
    inf   = if (taxa) tabela$ic_inf_pct else tabela$dif_ic_inf_pp,
    sup   = if (taxa) tabela$ic_sup_pct else tabela$dif_ic_sup_pp
  )
  if (all(is.na(d$valor))) stop("Nenhum grupo tem n suficiente para o gráfico.")

  d$grupo[is.na(d$grupo)] <- "(sem valor)"
  d$eh_ref <- !is.na(d$nota) & d$nota == "referência"
  d$rotulo <- paste0(d$grupo, ifelse(d$eh_ref, " (referência, n = ", " (n = "),
                     rotulo_num(d$n), ")")

  # Ordem no eixo y (o 1º nível fica embaixo). Ordenando: primeiro os
  # grupos sem valor, depois os demais em ordem crescente. Sem ordenar:
  # a ordem da tabela invertida, para a 1ª linha ficar no topo.
  if (ordenar) {
    niveis <- d$rotulo[order(!is.na(d$valor), d$valor)]
  } else {
    niveis <- rev(d$rotulo)
  }
  d$rotulo <- factor(d$rotulo, levels = niveis)

  com_valor <- d[!is.na(d$valor), ]
  sem_valor <- d[is.na(d$valor), ]

  p <- ggplot(com_valor, aes(x = valor, y = rotulo))

  if (!taxa) {
    p <- p + geom_vline(xintercept = 0, colour = cor_referencia, linewidth = 0.4)
  }

  p <- p +
    geom_linerange(aes(xmin = inf, xmax = sup), colour = cor_destaque,
                   linewidth = 0.8, na.rm = TRUE) +
    geom_point(aes(colour = eh_ref), size = 2.5) +
    scale_colour_manual(values = c("FALSE" = cor_destaque, "TRUE" = cor_referencia),
                        guide = "none") +
    scale_x_continuous(labels = function(x) {
      if (taxa) rotulo_pct(x, casas = NULL) else rotulo_pp(x, casas = NULL)
    }) +
    scale_y_discrete(drop = FALSE) +
    labs(x = if (taxa) "Taxa, com IC de 95%"
             else "Diferença para a referência, com IC de 95%",
         y = NULL)

  if (nrow(sem_valor) > 0) {
    p <- p + geom_text(data = sem_valor, aes(x = -Inf, y = rotulo),
                       label = "n insuficiente", hjust = 0, size = 3.2,
                       colour = cor_texto_sec)
  }

  p
}
