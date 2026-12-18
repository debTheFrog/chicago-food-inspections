# Inspeções sanitárias de Chicago

*Analysis of routine food inspections in Chicago, July 2018 to October 2026, with the rules pre-registered before the results. R, SQL (DuckDB) and Quarto; text in Portuguese.*

Análise de 59.760 inspeções sanitárias de rotina de Chicago, de 01/07/2018 até a data de corte, 31/10/2026, com as regras pré-registradas antes de calcular qualquer taxa por grupo.

<p align="center">
  <img src="figuras/mapa_reprovacao.png" width="520" alt="Mapa de Chicago com a taxa de reprovação suavizada de cada community area. As taxas mais altas ficam no sul e no noroeste da cidade; as duas mais baixas são as áreas dos aeroportos.">
</p>

## Principais achados

1. **Uma em cada quatro inspeções de rotina reprova:** 24,1% (IC de 95%: 23,7 a 24,5). O tipo de estabelecimento muda pouco essa taxa.
2. **O lugar pesa mais que o tipo, mas explica pouco.** Descontado o acaso, a *community area* (uma das 77 regiões oficiais da cidade) explica 1,46% da variância da reprovação; o tipo de estabelecimento, 0,27%.
3. **Entre as áreas, muda o destino do problema** (exploratório). A inspeção que encontra violação crítica ou grave termina em Pass w/ Conditions (PwC) se a violação é corrigida na hora, e em Fail se não é. A parte que termina em Fail vai de 26% a 70% conforme a área.
4. **O Pass w/ Conditions despencou** (exploratório): foi de 63,4% das rotinas nos 12 primeiros meses para 16,8% nos 12 últimos, enquanto o Fail mudou pouco. Isso reforça a escolha, feita antes de ver os dados, do Fail como desfecho principal.

*Exploratório:* padrão que apareceu nos dados, e não comparação fixada no pré-registro.

## Como o projeto foi feito

**Pré-registro.** As regras da análise (período, população, desfecho, chave do estabelecimento, incerteza) foram escritas em [`notas/decisoes.md`](notas/decisoes.md) antes de calcular qualquer taxa por grupo. Cada mudança posterior está registrada lá, com o motivo.

```mermaid
flowchart LR
  pre[/"notas/decisoes.md<br/>pré-registro"/]

  subgraph dados["Dados"]
    direction TB
    baixar["00_baixar.R<br/>baixa e registra o download"] --> ler["01_ler.R<br/>lê o CSV bruto"]
  end

  subgraph limpeza["Limpeza"]
    direction TB
    mapas["02a_criar_mapas.R<br/>grafias → grupos"] --> limpar["02_limpar.R<br/>aplica as decisões"] --> violacoes["03_separar_violacoes.R<br/>uma linha por violação"]
  end

  subgraph banco["Banco"]
    direction TB
    duckdb[("04_banco.R<br/>DuckDB + SQL")] --> validar(["05_validar.R<br/>refaz as regras em SQL"])
  end

  subgraph documentos["Documentos em Quarto"]
    direction TB
    analises["análises 01 a 04"]
    relatorio["relatório"]
  end

  exportar["06_exportar_powerbi.R<br/>Parquet para o Power BI"]

  dados --> limpeza --> banco -- "só se passar" --> documentos
  banco -- "só se passar" --> exportar
  pre -.-> limpeza
  pre -.-> banco
```

Toda taxa vem com intervalo de confiança de 95%, calculado por bootstrap por estabelecimento: as inspeções de um mesmo estabelecimento se parecem, e tratá-las como independentes daria intervalos estreitos demais.

## Estrutura do repositório

```
├── R/          scripts do pipeline (00 a 06) e funções compartilhadas
├── sql/        tabelas e views do banco DuckDB
├── analises/   as análises completas, em Quarto
├── relatorio/  o resumo do projeto, em Quarto
├── notas/      pré-registro, mapas de grafias, funis de limpeza e validação
└── figuras/    imagens deste README
```

## Como reproduzir

Os dados não estão no Git: a pasta `dados/` é criada pelo `R/00_baixar.R`, que baixa a versão do dia do portal. Com o `projeto.Rproj` aberto no RStudio:

```r
renv::restore()                     # pacotes nas versões do renv.lock
source("R/00_baixar.R")
source("R/01_ler.R")
source("R/02a_criar_mapas.R")       # aponta grafias que os mapas da D5 não conhecem
source("R/02_limpar.R")
source("R/03_separar_violacoes.R")
source("R/04_banco.R")
source("R/05_validar.R")            # se falhar, as análises param
source("R/06_exportar_powerbi.R")   # opcional: só para o painel do Power BI
```

Depois, renderize as análises e o `relatorio/index.qmd` (botão *Render* do RStudio); os HTML não vão para o Git. O `R/06_exportar_powerbi.R` grava as tabelas do banco em Parquet, em `dados/powerbi/`, porque o Power BI não lê o arquivo do DuckDB; a coluna `populacao_principal` marca a mesma população da taxa principal do relatório, e a `community_area` vem da mesma `atribuir_area()` do relatório. Os limites das áreas vão também em GeoJSON, para o mapa. Com um download novo, os números mudam: os deste README são dos dados até 31/10/2026.

## Limitações

- **Quem inspeciona.** O dataset não identifica o fiscal nem a equipe, então os achados 3 e 4 não separam uma mudança nos estabelecimentos de uma mudança na fiscalização.
- **Sem leitura causal.** Os achados descrevem grupos de inspeções; nenhum diz o que causa a reprovação.
- **Aeroportos e Navy Pier.** A taxa de O'Hare é quase só a do aeroporto, e a de Garfield Ridge é puxada para baixo pelo Midway. E 49 inspeções de rotina, todas no Navy Pier, ficam fora do mapa: o polígono oficial da cidade corta a ponta do píer.

## Dados e licença

Dados da City of Chicago, publicados no Chicago Data Portal: [Food Inspections](https://data.cityofchicago.org/Health-Human-Services/Food-Inspections/4ijn-s7e5) (4ijn-s7e5) e [Boundaries - Community Areas](https://data.cityofchicago.org/Facilities-Geographic-Boundaries/Boundaries-Community-Areas/igwz-8jzy) (igwz-8jzy). A licença MIT ([`LICENSE`](LICENSE)) vale só para o código: os dados não fazem parte do repositório e seguem os termos de uso do portal.
