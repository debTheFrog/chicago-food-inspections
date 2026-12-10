# Decisões de limpeza e análise

**Versão:** 1.0, fechada em 07/12/2026
**Dados que embasaram estas decisões:** `food_inspections_2026-11-09.csv` (318.177 inspeções, 17 colunas)
**Evidências:** `analises/01_inventario.qmd` (achados 1 a 12) e as verificações registradas no fim deste documento

Este documento é o **pré-registro** do projeto. As regras foram escritas antes de qualquer taxa por grupo ser calculada. O código obedece ao documento: cada trecho do `R/02_limpar.R` que implementa uma decisão leva um comentário como `# D1 — ver notas/decisoes.md`. Mudar uma decisão é permitido, mas só com registro no "Histórico de mudanças".

**Regra geral: marcar em vez de apagar.** O `02_limpar.R` cria colunas de marcação, e cada análise filtra o que precisa. Nenhuma linha válida é removida da base limpa, exceto as 112 cópias exatas (D4).

---

## Resumo

| Decisão | Escolha em uma linha | Status |
|---|---|---|
| D1 Período | Colunas `periodo` e `dentro_janela` (01/07/2018 até o último mês completo); séries de volume usam 2010 em diante | definida |
| D2 Denominador | Só inspeções conclusivas (Pass, Pass w/ Conditions, Fail) entram na taxa; as demais ficam marcadas | definida |
| D3 Pass w/ Conditions | Desfecho principal: Fail × (Pass + PwC). Secundário: (Fail + PwC) × Pass | definida |
| D4 Estabelecimento | Chave = licença limpa; métrica principal por inspeção; por estabelecimento = 1ª rotina do ano; só cópias exatas são removidas | definida (revisada) |
| D5 Agrupamentos | Tabelas de correspondência em CSV, por significado regulatório, nunca pela taxa | definida |
| D6 Reinspeção ↔ Fail | Liga à última inspeção conclusiva anterior do mesmo estabelecimento, dentro de N = 36 dias | definida |
| D7 Violações vazias | Conclusiva sem texto = 0 violações; não conclusiva = NA; Fail sem violação fica marcado | definida |
| D8 Localização | Ponto-no-polígono das community areas, só na análise espacial | definida |
| D9 População da métrica | Taxa principal só com inspeções de rotina; reclamação e licença à parte; reinspeção nunca em taxa agregada | definida |
| D10 Incerteza | IC 95% por bootstrap por estabelecimento; efeitos em pontos percentuais; n mínimo de 100 | definida |

**Números de referência nesta versão dos dados** (o `02_limpar.R` deve reproduzi-los):

| | Inspeções |
|---|---|
| Base lida | 318.177 |
| Cópias exatas removidas (D4) | 112 |
| Base limpa | 318.065 |
| Antes de 07/2018 | 172.783 (54%) |
| Janela de análise (01/07/2018 a 31/10/2026) | 145.111 |
| Conclusivas na janela | 121.749 (83,9%) |
| Rotina conclusiva na janela (população da taxa principal) | 59.760 |

---

## D1 — Período de análise

**Tipo:** filtro, implementado como marcação

**Pergunta:** que período de inspeções entra em cada análise?

**Opções:**
- A) Série completa (01/2010 até hoje) para tudo
- B) De 01/07/2018 até o último mês completo, apagando o resto
- C) De 01/2019 até o último mês completo
- D) De 01/07/2018 até uma data fixa digitada
- E) Marcar o período e filtrar por análise: taxas e violações a partir de 07/2018; séries de volume desde 2010

**Escolha:** E.

**Justificativa:**
- Em 07/2018 o procedimento de inspeção mudou (a descrição oficial do dataset traz uma nota sobre essa mudança; ver "Fontes"). O catálogo de violações passou de 46 para 64 códigos, e o mesmo número mudou de significado: o 34 era "Floors", com 71.794 ocorrências, e virou "Plant food properly cooked", com 6. Taxas e violações de antes e de depois usam réguas diferentes. Isso descarta A.
- Pass w/ Conditions passou de 9,6% para 21,1% das inspeções. Taxas de reprovação de antes e de depois não são comparáveis.
- Volume de inspeções, frequência de visitas e proporção de Out of Business não dependem do catálogo. Apagar o pré-2018 (B) perderia essas séries sem ganho. Isso descarta B.
- C perde 6 meses sem ganho metodológico: o corte relevante é a mudança de procedimento, não o ano civil.
- D contraria a escolha de análise viva. O mês mais recente está sempre incompleto: novembro/2026 tem 171 inspeções, contra uma mediana mensal de 1.600,5 em 2019.

**Regra da data de corte:** `data_corte` é o último dia do mês anterior ao mês da inspeção mais recente da base. Ela é calculada a partir dos próprios dados, e não da data do sistema. Nesta versão, `data_corte` = 31/10/2026.

**Pandemia:** 2020 fica dentro da janela (15.123 inspeções, o menor volume da série) e é sinalizado nos gráficos. Como análise de sensibilidade, os resultados principais são refeitos excluindo 03/2020 a 06/2021.

**Consequência:** 172.783 inspeções da base limpa (54%) ficam marcadas como `pre_2018` e entram só nas séries de volume. As 171 inspeções do mês incompleto ficam fora de tudo. A janela tem 145.111 inspeções.

**Implementação:** `R/02_limpar.R`, seção "D1". Colunas `periodo` ("pre_2018" / "pos_2018"), `mes_incompleto` (TRUE se a inspeção for posterior a `data_corte`) e `dentro_janela` (TRUE se for pós-2018 e até `data_corte`). As séries de volume desde 2010 filtram `!mes_incompleto`.

---

## D2 — Denominador da taxa

**Tipo:** definição

**Pergunta:** quais inspeções contam no denominador da taxa de reprovação?

**Opções:**
- A) Todas as inspeções
- B) Só as conclusivas (Pass, Pass w/ Conditions, Fail), marcando as demais
- C) Só as conclusivas, apagando as demais

**Escolha:** B.

**Justificativa:**
- Desde 07/2018, 16,1% das inspeções não avaliaram condições sanitárias: Out of Business 7,4%, No Entry 6,3%, Not Ready 2,4%, e Business Not Located é residual. Nessas visitas, o fiscal não observou a cozinha. Contá-las como "não reprovação" (A) diluiria a taxa com visitas que não mediram nada.
- Essas visitas são informação operacional valiosa ("quantas visitas encontraram o estabelecimento fechado?"). Apagá-las (C) perderia essa análise.

**Consequência:** das 145.111 inspeções da janela, 121.749 são conclusivas. As outras 23.362 (16,1%) ficam fora de toda taxa de reprovação e continuam disponíveis para a análise operacional.

**Implementação:** `R/02_limpar.R`, seção "D2". Colunas `resultado` (categoria padronizada) e `avaliou_condicoes` (TRUE se Pass, Pass w/ Conditions ou Fail).

---

## D3 — Pass w/ Conditions

**Tipo:** definição

**Pergunta:** como tratar Pass w/ Conditions na taxa de reprovação?

**Opções:**
- A) Como aprovado: `Fail / (Pass + PwC + Fail)`
- B) Excluir do denominador: `Fail / (Pass + Fail)`
- C) Como reprovado: `(Fail + PwC) / (Pass + PwC + Fail)`
- D) A como desfecho principal e C como secundário, com categoria própria na descritiva

**Escolha:** D.

**Justificativa:**
- Pela descrição oficial do dataset (ver "Fontes"), Pass w/ Conditions significa que foram encontradas violações críticas ou graves, **mas corrigidas durante a inspeção**. Fail significa violações críticas ou graves que **não puderam ser corrigidas** durante a inspeção. São situações diferentes, e por isso A é o desfecho principal. A mesma descrição avisa que Fail não significa necessariamente que a licença foi suspensa, então nenhum dos dois desfechos é interpretado como "fechamento".
- **B é rejeitada por um motivo estatístico:** ela exclui observações com base no valor do próprio desfecho. Cerca de 25% das inspeções conclusivas (21,1 ÷ 84,0) seriam descartadas justamente por terem um certo resultado, o que é seleção pela variável resposta. A taxa sobe de 22,7% para 30,3% sem que nada no mundo tenha mudado.
- C sozinha trataria "corrigido na hora" como igual a "não corrigível" e perderia a distinção que o próprio departamento faz. Mas ela mede algo útil ("foi encontrado algum problema crítico ou grave?"), por isso fica como desfecho secundário.

**Consequência:** duas variáveis de desfecho, sempre com a mesma população e o mesmo denominador. A descritiva mostra as três categorias separadas.

**Implementação:** `R/02_limpar.R`, seção "D3". Colunas `reprovou` (1 se Fail; 0 se Pass ou PwC; NA se não conclusiva) e `nao_conforme` (1 se Fail ou PwC; 0 se Pass; NA se não conclusiva).

---

## D4 — Chave do estabelecimento e unidade da métrica

**Tipo:** identidade

**Pergunta:** o que identifica "o mesmo estabelecimento", e a taxa principal é por inspeção ou por estabelecimento?

**Opções para a chave:**
- A) Licença limpa
- B) Licença + endereço
- C) Nome + endereço normalizados

**Escolha (chave):** A, com marcações.

**Opções para a unidade:**
- A) Por inspeção
- B) Por estabelecimento: "reprovou ao menos uma vez no período"
- C) Por estabelecimento com exposição padronizada: resultado da 1ª inspeção de rotina de cada estabelecimento em cada ano civil

**Escolha (unidade):** A como métrica principal; C quando a pergunta for sobre estabelecimentos.

**Justificativa:**
- Das 49.346 licenças válidas, 99,3% aparecem num único endereço e 97,4% com um único nome. A licença é uma boa chave na grande maioria dos casos.
- O endereço não serve como chave: só 45,9% dos endereços têm uma única licença, e 18,1% têm 4 ou mais. B e C dividiriam o mesmo estabelecimento em vários sempre que o endereço ou o nome aparecesse com grafias diferentes. Esse erro seria maior que o dos 0,7% de licenças com mais de um endereço.
- A unidade B é rejeitada porque depende de quantas vezes o estabelecimento foi inspecionado. Com probabilidade constante `p` de reprovar, a chance de reprovar ao menos uma vez em `n` inspeções é `1 − (1 − p)^n`. Com p = 0,227, isso dá 22,7% para n = 1 e 64,3% para n = 4. E a frequência não é aleatória: pela descrição oficial, estabelecimentos de Risk 1 são inspecionados com mais frequência. Na unidade B, o grupo de risco alto pareceria "pior" só por ser visitado mais vezes.
- A unidade C fixa a exposição (uma inspeção por estabelecimento por ano) e elimina esse viés.

**Regras de limpeza:**
- Licença vazia ou "0" → `estab_id` = NA. Essas 859 linhas da base lida (19 vazias e 840 com "0"; 853 depois da remoção das cópias exatas) entram nas taxas por inspeção e ficam fora das análises por estabelecimento (persistência, transições, reinspeção).
- Licença com mais de um endereço → mantém a licença como chave e marca `licenca_multi_endereco = TRUE`. Sensibilidade: as análises por estabelecimento são refeitas sem elas.
- **Cópias exatas:** linhas com todas as colunas iguais, exceto o `inspection_id`, são a mesma inspeção registrada mais de uma vez. Fica a de menor `inspection_id`, comparado como número, e as demais são removidas. São 102 grupos e 112 linhas excedentes (60 delas Out of Business; só 16 no pós-07/2018).
- **Possíveis duplicatas:** depois da remoção, linhas com licença válida que ainda repetem licença + data + tipo de inspeção + resultado ficam marcadas com `possivel_duplicata = TRUE`, e não são removidas. São 977 linhas em 285 grupos (128 na janela). Sensibilidade: as análises por estabelecimento são refeitas sem elas.

**Por que a regra de duplicatas foi revisada:** a definição original (licença + data + tipo + resultado) removeria 798 linhas, mas a maioria não é duplicada. Dos 364 grupos, 133 têm mais de um nome ou endereço e 139 têm dois ou mais textos de violação diferentes. O caso extremo é a licença 1354323 em 07/06/2010: 57 inspeções Canvass/Pass com 42 textos de violação distintos, ou seja, vários pontos inspecionados sob a mesma licença. Remover essas linhas apagaria inspeções reais. Só a cópia exata é certamente redundante; o resto é ambíguo e, pela regra geral, fica marcado.

**Consequência:** 112 linhas removidas, as únicas remoções do projeto. 977 linhas marcadas como possível duplicata. Cerca de 0,7% das licenças ficam marcadas como multiendereço. Na janela, 153 das 59.760 inspeções de rotina conclusivas não têm licença válida e ficam fora da unidade C.

**Implementação:** `R/02_limpar.R`, seção "D4". Remoção das cópias exatas logo depois da conversão de tipos, com a contagem registrada no funil; colunas `estab_id`, `licenca_multi_endereco` e `possivel_duplicata`.

---

## D5 — Agrupamentos

**Tipo:** recodificação

**Pergunta:** como agrupar tipo de estabelecimento, tipo de inspeção e risco?

**Princípio (inegociável):** os grupos são definidos pelo **significado regulatório** de cada categoria. **Nenhum agrupamento usa a taxa de reprovação como critério.** Agrupar categorias porque "reprovam parecido" tornaria as comparações circulares.

### Tipo de estabelecimento

`facility_type` tem 528 grafias (473 depois de padronizar maiúsculas e espaços). Dez valores cobrem 95% das inspeções: 9 tipos reais e o vazio. Regra: padronizar o texto, classificar à mão os valores listados abaixo e mandar para "Outros" todo valor que não estiver no mapa.

| Grupo | Exemplos de valores originais |
|---|---|
| Restaurante | RESTAURANT |
| Mercado | GROCERY STORE, SUPERMARKET |
| Escola | SCHOOL, CHARTER SCHOOL, PRIVATE SCHOOL |
| Creche | DAYCARE, CHILDREN'S SERVICES FACILITY |
| Padaria | BAKERY |
| Saúde e longa permanência | HOSPITAL, LONG TERM CARE, NURSING HOME |
| Bar | TAVERN, BAR |
| Loja de conveniência | GAS STATION, CONVENIENCE STORE |
| Catering e cozinha compartilhada | CATERING, SHARED KITCHEN |
| Móvel | MOBILE FOOD DISPENSER, FOOD TRUCK |
| Outros | todo valor que não está no mapa |
| Desconhecido | vazio (5.361 linhas) |

Escola e creche ficam separadas: atendem populações diferentes e têm regras diferentes. "Desconhecido" não vai para "Outros", porque não saber o tipo é diferente de ser um tipo raro.

**Regras da revisão manual do mapa** (aplicadas aos 473 valores, sempre pelo significado do nome):
- **Tipos combinados** ("GROCERY/RESTAURANT"): vale o primeiro termo que corresponde a um grupo da D5, porque é a atividade nomeada primeiro no registro. Exemplos: GROCERY/RESTAURANT → Mercado; RESTAURANT/GROCERY STORE → Restaurante; LIQUOR/GROCERY STORE/BAR → Mercado (LIQUOR não é grupo da D5).
- **Grafias erradas e abreviações** seguem o valor correto: CHILDERN'S SERVICES FACILITY → Creche; LONG-TERM CARE → Saúde e longa permanência; MFD TRUCK e MOBILPREPARED FOOD VENDOR → Móvel; REST/ROOFTOP → Restaurante.
- **Coincidências de palavra não definem o grupo:** escolas de culinária (COOKING, CULINARY, PASTRY e TEACHING SCHOOL) não são Escola; JUICE BAR, SMOOTHIE BAR e PROTEIN SHAKE BAR não são Bar; ADULT DAYCARE e SENIOR DAY CARE não são Creche. Todos vão para Outros.

Resultado na base completa (318.177 linhas): Restaurante 67,9%, Mercado 12,1%, Escola 6,4%, Creche 5,2%, Outros 2,1%, Desconhecido 1,7%, Padaria 1,4%, Saúde e longa permanência 1,1%, Catering e cozinha compartilhada 0,9%, Móvel 0,8%, Bar 0,2%, Loja de conveniência 0,2%.

### Tipo de inspeção

As regras são aplicadas nesta ordem, sobre o texto padronizado. A primeira que casar define o grupo:

1. Vazio → **Desconhecido**
2. Contém "RE-INSP" ou "REINSP" → **Reinspeção**
3. Contém "CANVASS" → **Rotina**
4. Contém "COMPLAINT" ou "FOOD POISONING" → **Reclamação**. Suspected Food Poisoning também é marcado em `suspeita_intoxicacao`.
5. Contém "LICENSE" → **Licença**
6. Qualquer outro valor (Recent Inspection, Non-Inspection, Consultation etc.) → **Outros**

A ordem importa: "Canvass Re-Inspection" é reinspeção, não rotina.

Na revisão do mapa, seis valores de uma ou poucas linhas que as regras classificavam mal foram corrigidos pelo significado: CANVAS → Rotina; "CANVASS RE INSPECTION OF CLOSE UP" (com espaço) → Reinspeção; SFP e "SFP RECENTLY INSPECTED" (SFP = Suspected Food Poisoning), "FIRE/COMPLAIN" e "TWO PEOPLE ATE AND GOT SICK." → Reclamação. Os 604 "LICENSE-TASK FORCE" ficam em Licença, como manda a regra 5. No `02_limpar.R`, `suspeita_intoxicacao` marca tanto "FOOD POISONING" quanto "SFP".

Distribuição das 121.749 inspeções conclusivas da janela, na base limpa: Rotina 59.760 (49,1%), Reinspeção 28.322 (23,3%), Licença 16.814 (13,8%), Reclamação 16.546 (13,6%), Outros 307 (0,3%).

### Risco

Risk 1 → Alto; Risk 2 → Médio; Risk 3 → Baixo; "All" (90 linhas) e vazio (89 linhas) → Desconhecido.

**Implementação:** as correspondências ficam em `notas/mapa_inspection_type.csv` (colunas `valor_original`, `grupo` e `n`) e `notas/mapa_facility_type.csv` (as mesmas, mais `pct_acumulado` e `sugestao`, que guarda o rascunho automático: comparar `sugestao` com `grupo` mostra o que a revisão manual mudou). O `R/02a_criar_mapas.R` gera o rascunho, nunca sobrescreve um mapa revisado e, a cada rodada, valida os mapas contra os dados atuais: para se houver grupo fora da D5 ou valor repetido, e avisa quando um download novo traz grafias que o mapa não conhece. O `02_limpar.R` aplica os mapas com um join, e não com um `case_when` escrito no código, para que a tabela fique auditável e versionada. Valor ausente do mapa vai para "Outros".

---

## D6 — Ligação reinspeção ↔ Fail

**Tipo:** identidade · definida na fase do SQL (era provisória)

**Pergunta:** a qual inspeção anterior cada reinspeção se refere?

**Escolha:** a reinspeção se liga à **última inspeção conclusiva anterior** do mesmo `estab_id`, se essa inspeção for Fail ou Pass w/ Conditions e tiver ocorrido até **N dias** antes. Se houver dois Fail antes, vale o mais recente. Uma reinspeção sem origem encontrada fica marcada como `origem_nao_identificada`.

**Como N será definido:** pelo percentil 95 da distribuição dos intervalos "Fail → próxima inspeção do mesmo estabelecimento", calculada no SQL, com teto de 180 dias. O valor encontrado será registrado no "Histórico de mudanças" antes de qualquer análise operacional.

**Por que provisória é aceitável:** N é uma escala de tempo, não uma taxa. Ele é definido pela distribuição dos intervalos, sem olhar resultados por grupo, então não abre espaço para escolher o N "que dá a melhor história".

**Censura à direita:** só entram no cálculo os Fails da janela ocorridos até 180 dias antes de `data_corte`. Um Fail recente ainda não teve tempo de receber a próxima visita, e incluí-lo deixaria só os retornos rápidos, puxando o percentil para baixo.

**Ordem no mesmo dia:** 2.008 pares estabelecimento + dia têm duas ou mais inspeções. A ordem é data e, no mesmo dia, `inspection_id`. O ID não é perfeitamente cronológico entre dias diferentes, mas dentro do mesmo dia é a única informação disponível: a ordem é presumida.

**Resultado nesta versão dos dados:** 26.160 Fails usados (101 sem inspeção seguinte). Mediana de 7 dias até a próxima inspeção, percentil 90 de 18 e percentil 95 de 36 dias. **N = 36 dias** (abaixo do teto de 180). O valor é estável à regra de censura: 35 dias sem restrição e 37 exigindo 365 dias. A janela tem 28.665 reinspeções. 78 não têm licença válida e ficam fora da ligação, como manda a D4. Das 28.587 restantes, 27.229 ficam ligadas a uma origem. As demais ficam com `origem_nao_identificada`: 1.061 porque a conclusiva anterior foi há mais de N dias, 256 porque ela foi Pass e 41 porque não há conclusiva anterior.

**Implementação:** `sql/02_views_operacionais.sql`. A view `inspecoes_sequencia` usa `LAG` / `LEAD` por `estab_id`; a tabela `parametros_d6` guarda o N; a view `reinspecoes_origem` usa `LAST_VALUE(... IGNORE NULLS)` para achar a última conclusiva anterior e registra o motivo quando não há origem. Como `data_corte`, o N é recalculado a cada download, pela mesma regra.

---

## D7 — Campo de violações vazio

**Tipo:** definição

**Pergunta:** o que significa `violations` vazio?

**Escolha:**
- Inspeção **conclusiva** com texto vazio → `n_violacoes = 0`.
- Inspeção **não conclusiva** → `n_violacoes = NA`. Nada foi avaliado, então 0 seria uma afirmação falsa.
- **Fail sem violação registrada** (715 desde 07/2018) → `fail_sem_violacao = TRUE`. Essas inspeções continuam nas taxas de reprovação, porque o resultado é o dado mais confiável da linha, e ficam fora das análises sobre o conteúdo das violações.

**Justificativa:** no pós-2018, o texto vem vazio em 29,8% dos Pass e em só 2,6% dos Fail. Se o vazio fosse uma falha de registro, atingiria os resultados de forma parecida. Como quase nunca atinge o Fail, a leitura "vazio = nenhuma violação" é a mais coerente. Nas não conclusivas, o vazio aparece em praticamente 100% das linhas, porque a inspeção não aconteceu.

**Consequência:** a distinção entre 0 e NA impede que visitas a estabelecimentos fechados apareçam como "inspeções sem violação".

**Implementação:** `R/02_limpar.R`, seção "D7". `n_violacoes` conta itens distintos do catálogo: quando o mesmo número aparece mais de uma vez na inspeção (observações diferentes do mesmo item), ele conta uma vez só. A separação do texto em uma linha por violação fica no `R/03_separar_violacoes.R` e usa só as inspeções conclusivas do pós-2018: 121.887 inspeções, das quais 101.401 têm violação registrada, somando 504.556 observações (número, descrição e comentário do fiscal) em 445.789 itens distintos. As 450 não conclusivas do pós-2018 que trazem texto (No Entry 378, Not Ready 52, Out of Business 20) ficam fora da tabela, pela própria regra: nada foi avaliado. O texto delas continua na base limpa.

---

## D8 — Localização

**Tipo:** filtro, implementado como marcação

**Pergunta:** como decidir se uma inspeção está em Chicago e se pode ir para o mapa?

**Opções:**
- A) Filtrar pelo campo `city`
- B) Caixa retangular de latitude/longitude
- C) Ponto-no-polígono com os limites das 77 community areas

**Escolha:** C, aplicada só na análise espacial.

**Justificativa:**
- O campo `city` reflete o endereço digitado, não a jurisdição. Só 316.854 linhas têm exatamente "CHICAGO"; há mais de dez grafias (CCHICAGO, CHICAGOO, 312CHICAGO...) e 185 cidades vazias. Das 467 linhas com cidade diferente de Chicago ou vazia, 206 têm coordenadas dentro de Chicago. Filtrar por `city` (A) descartaria inspeções válidas.
- Uma caixa retangular inclui pedaços de municípios vizinhos. Isso descarta B.
- O polígono oficial é exato e, de quebra, atribui a community area de cada inspeção.

**Por que só na análise espacial:** nenhuma análise não espacial depende da localização, e todas mantêm as linhas. Calcular o polígono no `02_limpar.R` colocaria o pacote `sf` e um segundo download dentro do núcleo do projeto sem necessidade.

**Consequência:** as 1.064 inspeções sem coordenadas, e as que caírem fora do polígono, ficam fora só dos mapas e das taxas por área. O número de inspeções fora do polígono é registrado no "Histórico de mudanças" quando a análise espacial for feita. Ele não altera a regra, só mede seu efeito.

**Implementação:** fase espacial (`analises/04_espacial.qmd`). Os limites das community areas entram no `R/00_baixar.R` nessa fase (dataset *Boundaries - Community Areas*; ver "Fontes"); o cálculo usa o pacote `sf`, com projeção EPSG:3435, e cria as colunas `dentro_chicago` e `community_area`. Sem coordenadas, `dentro_chicago` fica `NA`. Um ponto exatamente na divisa entre duas áreas cai nas duas e fica com a de menor número.

---

## D9 — População da métrica principal

**Tipo:** definição

**Pergunta:** que tipos de inspeção entram na taxa de reprovação "oficial" do projeto?

**Opções:**
- A) Todas as inspeções conclusivas
- B) Só rotina
- C) Rotina como métrica principal; reclamação e licença reportadas à parte; reinspeção fora de qualquer taxa agregada

**Escolha:** C.

**Justificativa:** os tipos de inspeção não são amostras comparáveis da mesma população.
- **Reclamação** só acontece quando alguém suspeita de um problema, e tende a inflar a taxa.
- **Reinspeção** só acontece depois de Fail ou PwC, então está condicionada ao desfecho anterior.
- **Licença** é feita antes de o estabelecimento abrir.
- **Rotina** (canvass) é, pela descrição oficial, o tipo mais comum, feito com frequência ligada ao risco. É o que mais se aproxima de uma amostra dos estabelecimentos em funcionamento.

Misturar os tipos (A) faria comparações como "restaurante × mercado" refletirem quem recebe mais reclamações. B descartaria informação útil: a diferença entre rotina e reclamação é, em si, um resultado operacional.

**Consequência:** a taxa principal deixa de ser os 22,7% do inventário, que misturam todos os tipos. A população da métrica principal tem 59.760 inspeções de rotina conclusivas na janela, 49,1% das 121.749 conclusivas. Isso é suficiente para todas as comparações pré-especificadas da D10.

**Implementação:** nas análises, `filter(dentro_janela, avaliou_condicoes, tipo_inspecao == "Rotina")` para a métrica principal.

---

## D10 — Incerteza e comparações

**Tipo:** definição (método)

**Pergunta:** como medir a incerteza e evitar conclusões frágeis?

**Escolha:**
1. **Intervalos de confiança de 95% por bootstrap por estabelecimento:** reamostrando `estab_id`, com 1.000 réplicas e `set.seed(2026)`. As inspeções do mesmo estabelecimento não são independentes, e um intervalo de Wilson sobre inspeções subestimaria a incerteza. Linhas sem `estab_id` entram como estabelecimentos de uma inspeção só.
2. **Diferenças em pontos percentuais, com IC,** como resultado principal das comparações. Com centenas de milhares de linhas, quase qualquer diferença é "significativa". O p-valor é secundário; o que se interpreta é o tamanho do efeito (diferença em p.p., V de Cramér).
3. **n mínimo de 100 inspeções** para reportar a taxa de um grupo; abaixo disso, a tabela mostra "n insuficiente". Na análise espacial, as taxas por área usam suavização Bayes empírica.
4. **Comparações pré-especificadas:** tipo de estabelecimento, risco, tipo de inspeção (descritivo), ano, mês do ano e community area. Qualquer outra comparação é rotulada como exploratória no relatório.

**Implementação:** função `taxa_com_ic()` em `R/funcoes.R`, usada por todas as análises. Detalhes fixados antes de qualquer taxa real:
- Intervalo pelo método percentil (2,5% e 97,5% das 1.000 réplicas). Em cada réplica, todos os grupos usam o mesmo sorteio de estabelecimentos. Por isso, a diferença para o grupo de referência é calculada dentro de cada réplica, e o IC dela respeita os estabelecimentos que aparecem nos dois grupos (por exemplo, em dois anos).
- A função recebe os dados já filtrados pela análise e para com erro se o desfecho tiver NA. Isso força o filtro explícito de `avaliou_condicoes` (D2), em vez de descartar linhas em silêncio.
- Grupo com menos de 100 inspeções não tem taxa, eventos nem IC reportados, porque os eventos com n pequeno já revelariam a taxa. A tabela mostra o n, o número de estabelecimentos e a nota "n insuficiente".
- Validação com dados simulados (300 estabelecimentos, 3,6 inspeções cada, como na D9; 400 repetições): o IC de 95% cobriu o valor verdadeiro em 95,2% e 96,5% das vezes, em dois níveis de agrupamento. O intervalo de Wilson cobriu 91,8% e 88,2%. Para uma diferença de +5 p.p. entre dois anos com os mesmos estabelecimentos, a cobertura foi de 94,2%.
- O V de Cramér vem da `v_cramer()`, também em `R/funcoes.R`, calculado sobre os grupos com taxa reportada. Com desfecho 0/1, V² é a fração da variância do desfecho explicada pelo grupo; a função foi conferida contra o `chisq.test()` e contra o R² de uma regressão nos grupos.
- As referências de cada comparação, o uso só de anos completos na comparação por mês do ano e o critério de "conclusão muda" nas análises de sensibilidade estão escritos na `analises/02_descritiva.qmd`, definidos antes da primeira renderização.
- Na `analises/03_operacional.qmd`, também definidos antes da primeira renderização: o horizonte de 180 dias depois de cada Fail (o mesmo da censura da D6), o limite comum para o intervalo entre rotinas (a distância entre 01/2010 e 01/07/2018) e as três versões de sensibilidade, aplicadas aos pares de inspeções do mesmo estabelecimento.
- Na `analises/04_espacial.qmd`, também definidos antes da primeira renderização:
  - **Suavização Bayes empírica:** método dos momentos de Marshall (1991). A taxa suavizada é `mu + B * (taxa bruta − mu)`, com `B = tau2 / (tau2 + sigma2 / n)`, em que `mu` é a taxa da cidade e `tau2` é a variância entre as áreas já sem o ruído. O ruído `sigma2 / n` é a variância binomial multiplicada pelo efeito de desenho, porque as inspeções do mesmo estabelecimento não são independentes. O efeito de desenho é a mediana, entre as áreas com IC, da variância do bootstrap por estabelecimento dividida pela binomial; o erro-padrão do bootstrap sai da largura do IC de 95%. A taxa suavizada vale para todas as áreas com inspeção, inclusive as com menos de 100; a taxa bruta continua seguindo o n mínimo.
  - **Leitura do V²:** o V² de cada agrupamento aparece ao lado do V² do acaso, a média de 1.000 permutações dos grupos entre estabelecimentos (semente 2026).
  - **Sensibilidade:** quatro versões. Sem a pandemia e a unidade C são comparadas com a análise por inspeção; a unidade C sem licenças multiendereço e sem possíveis duplicatas, com a unidade C. Vale a regra de "conclusão muda" da 02, e a ordem das taxas suavizadas é comparada pela correlação de postos (Spearman).
- Validação da suavização e da permutação com dados simulados: 77 áreas, 3,6 inspeções por estabelecimento, correlação de 0,09 entre inspeções do mesmo estabelecimento e 30 repetições por cenário.
  - **Áreas diferentes** (desvio-padrão verdadeiro de 4 p.p.): o desvio estimado foi de 3,97 p.p., e o erro (raiz do erro quadrático médio) caiu de 1,98 p.p. na taxa bruta para 1,70 p.p. na suavizada.
  - **Áreas iguais:** o erro caiu de 2,05 p.p. para 0,23 p.p.; sem o efeito de desenho, ficaria em 0,38 p.p. O V² observado médio (0,132%) coincidiu com o V² médio das permutações (0,132%). A fórmula para inspeções independentes, (grupos − 1) / n, daria 0,101%.
  - **Efeito de desenho:** o estimado ficou entre 1,27 e 1,28, perto do 1,30 previsto pela teoria.

---

## Verificações feitas antes do fechamento

Todas são contagens descritivas e não calculam nenhuma taxa por grupo, então não violam o pré-registro.

| # | O que foi contado | Resultado | Alimenta |
|---|---|---|---|
| 1 | Inspeções conclusivas na janela, por tipo de inspeção agrupado | Rotina 59.762; Reinspeção 28.323; Licença 16.816; Reclamação 16.546; Outros 307 (antes da remoção das cópias exatas) | D5, D9 |
| 2 | Valores de `facility_type` que cobrem 95% das inspeções | 10 (9 tipos reais + vazio) | D5 |
| 3 | Linhas com risco "All" ou vazio | 90 + 89 | D5 |
| 4 | Definição que gerou as 798 duplicatas | licença + data + tipo + resultado, só entre licenças válidas; revisada em 07/12/2026 (ver D4) | D4 |
| 9 | Conteúdo dos grupos de duplicatas da definição original | só 112 linhas são cópias exatas; 133 grupos têm mais de um nome ou endereço e 139 têm textos de violação diferentes | D4 |
| 5 | Linhas sem licença utilizável | 859 (19 vazias + 840 "0") | D4 |
| 6 | `violations` vazio entre Pass e entre Fail, pós-2018 | 29,8% × 2,6% | D7 |
| 7 | Período a que se referem os 16,1% (não conclusivas) e os 21,1% (PwC) | pós-07/2018 | D2, D3 |
| 8 | Inspeções fora do polígono de Chicago | feita em 10/12/2026, com dados até 31/10/2026. Base limpa: 324 (0,10%) fora do polígono, 1.064 (0,33%) sem coordenadas e 0 na divisa entre duas áreas. Das 324, 319 são do Navy Pier (700, 800 e 900 E Grand Ave), a menos de 3 m do limite. Na rotina conclusiva da janela, 49 ficam fora, e a taxa de reprovação é 24,1% com ou sem elas | D8 |

---

## Fontes

- Dataset: *Food Inspections*, City of Chicago Data Portal, ID `4ijn-s7e5`. <https://data.cityofchicago.org/Health-Human-Services/Food-Inspections/4ijn-s7e5>
- Descrição dos campos (definições de Results, Risk e Inspection Type), PDF publicado junto com o dataset: <https://data.cityofchicago.org/api/assets/BAD5301B-681A-4202-9D25-51B2CAE672FF>. O documento é anterior a 2018 e usa os termos "critical" e "serious" para as violações.
- Nota sobre a mudança de procedimento de 01/07/2018, indicada na descrição do dataset: <http://bit.ly/2yWd2JB>
- Limites das 77 community areas (D8): *Boundaries - Community Areas*, City of Chicago Data Portal, ID `igwz-8jzy`, com a geometria em texto (WKT), em longitude e latitude. <https://data.cityofchicago.org/d/igwz-8jzy>

---

## Histórico de mudanças

| Data | Decisão | Mudança | Motivo |
|---|---|---|---|
| 07/12/2026 | todas | Versão 1.0 fechada | Verificações 1 a 7 concluídas; a 8 foi adiada para a fase espacial |
| 07/12/2026 | D5 | Mapas de agrupamento revisados; regras da revisão manual registradas na D5 | Os grupos não mudaram. A revisão resolveu tipos combinados, grafias erradas e coincidências de palavra. A distribuição das conclusivas da janela por tipo de inspeção não se alterou. |
| 07/12/2026 | D4 | Remoção restrita às 112 cópias exatas; os demais grupos da regra original (licença + data + tipo + resultado) passam a ser marcados com `possivel_duplicata`. Números de referência atualizados para a base limpa. | Ao preparar o 02, a verificação 9 mostrou que a regra original removeria 798 linhas, a maioria de inspeções distintas (nomes, endereços ou violações diferentes). Mudança motivada pela qualidade do dado; nenhuma taxa foi calculada. |
| 07/12/2026 | D1 | Coluna `mes_incompleto` acrescentada à implementação | Sem ela, as séries de volume desde 2010 não teriam como excluir o mês incompleto, como a D1 manda. A regra não mudou. |
| 09/12/2026 | D6 | Deixa de ser provisória: N = 36 dias. Cálculo restrito a Fails ocorridos até 180 dias antes de `data_corte`; desempate no mesmo dia pelo `inspection_id` | Registro previsto na própria D6, feito antes de qualquer análise operacional. A restrição corrige a censura à direita e muda o N em 1 dia (35 → 36). Nenhuma taxa foi calculada. |
| 10/12/2026 | D8 | Verificação 8 concluída: 324 inspeções da base limpa (0,10%) fora do polígono, 319 delas no Navy Pier; 49 na rotina conclusiva da janela. A regra não muda. | Registro previsto na própria D8. O polígono oficial deixa a ponta do Navy Pier fora da cidade. O efeito na taxa de reprovação é desprezível (24,1% nos dois casos); o custo fica registrado como limitação da análise espacial. |
