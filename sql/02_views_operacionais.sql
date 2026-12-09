-- =============================================================
-- 02_views_operacionais.sql
-- Objetivo: ordenar as inspeções de cada estabelecimento no tempo e
--           ligar cada reinspeção à inspeção que a originou (D6).
-- Entrada:  tabela inspecoes (01_tabelas.sql)
-- Saída:    view inspecoes_sequencia, tabela parametros_d6 e view
--           reinspecoes_origem
-- Regra:    nenhuma taxa é calculada aqui. O único número novo é o N
--           da D6, que é uma escala de tempo (dias).
-- Obs.:     o R/04_banco.R remove os comentários (--) e separa os
--           comandos pelo ponto e vírgula do fim de cada um
-- =============================================================


-- ---- 1. Sequência de inspeções por estabelecimento -----------
-- LAG olha a linha anterior e LEAD a seguinte, dentro de cada
-- estabelecimento (PARTITION BY), em ordem de data (ORDER BY).
-- Desempate no mesmo dia: inspection_id. O ID não é perfeitamente
-- cronológico entre dias diferentes, mas dentro do mesmo dia é a
-- única informação de ordem disponível: a ordem é presumida.
-- Para achar esses casos: dias_desde_anterior = 0.
-- Usa a base inteira, sem filtrar a janela: uma inspeção de 07/2018
-- precisa enxergar a anterior, de 06/2018. Quem filtra é a análise.
-- Data menos data dá o número de dias.
CREATE VIEW inspecoes_sequencia AS
SELECT
    inspection_id,
    estab_id,
    data_inspecao,
    tipo_inspecao,
    resultado,
    avaliou_condicoes,
    dentro_janela,
    possivel_duplicata,
    LAG(inspection_id)  OVER w                  AS id_anterior,
    LAG(data_inspecao)  OVER w                  AS data_anterior,
    LAG(tipo_inspecao)  OVER w                  AS tipo_anterior,
    LAG(resultado)      OVER w                  AS resultado_anterior,
    data_inspecao - LAG(data_inspecao) OVER w   AS dias_desde_anterior,
    LEAD(inspection_id) OVER w                  AS id_seguinte,
    LEAD(data_inspecao) OVER w                  AS data_seguinte,
    LEAD(tipo_inspecao) OVER w                  AS tipo_seguinte,
    LEAD(data_inspecao) OVER w - data_inspecao  AS dias_ate_seguinte
FROM inspecoes
WHERE estab_id IS NOT NULL
WINDOW w AS (PARTITION BY estab_id ORDER BY data_inspecao, inspection_id);


-- ---- 2. N da D6 ----------------------------------------------
-- N = percentil 95 dos intervalos "Fail -> próxima inspeção do mesmo
-- estabelecimento", com teto de 180 dias.
-- Só entram Fails da janela ocorridos até 180 dias antes da data de
-- corte. Motivo (censura à direita): um Fail recente ainda não teve
-- tempo de receber a próxima visita, e só os retornos rápidos
-- apareceriam, puxando o percentil para baixo.
-- data_corte é calculada como no 02_limpar.R: último dia do mês
-- anterior ao da inspeção mais recente.
-- Fail sem nenhuma inspeção seguinte não tem intervalo e fica de fora
-- do percentil, mas é contado em fails_sem_seguinte.
CREATE TABLE parametros_d6 AS
WITH corte AS (
    SELECT CAST(DATE_TRUNC('month', MAX(data_inspecao)) - INTERVAL 1 DAY AS DATE) AS data_corte
    FROM inspecoes
),
fails AS (
    SELECT s.dias_ate_seguinte
    FROM inspecoes_sequencia AS s
    CROSS JOIN corte AS c
    WHERE s.resultado = 'Fail'
      AND s.dentro_janela
      AND s.data_inspecao <= c.data_corte - 180
)
SELECT
    (SELECT data_corte FROM corte)                          AS data_corte,
    COUNT(*)                                                AS fails_usados,
    COUNT(*) - COUNT(dias_ate_seguinte)                     AS fails_sem_seguinte,
    QUANTILE_CONT(dias_ate_seguinte, 0.95)                  AS p95_dias,
    CAST(LEAST(CEIL(QUANTILE_CONT(dias_ate_seguinte, 0.95)), 180) AS INTEGER) AS n_dias
FROM fails;


-- ---- 3. Origem de cada reinspeção (D6) -----------------------
-- A origem é a ÚLTIMA INSPEÇÃO CONCLUSIVA ANTERIOR do mesmo
-- estabelecimento. Um No Entry no meio do caminho não vira origem.
-- LAST_VALUE(... IGNORE NULLS) com a moldura "todas as linhas
-- anteriores, sem a atual" devolve o ID da conclusiva mais recente
-- antes de cada linha. Se houver dois Fail antes, vale o mais recente.
-- A ligação só vale se a origem foi Fail ou Pass w/ Conditions e
-- ocorreu até N dias antes. Senão, origem_nao_identificada = TRUE, e
-- motivo_sem_origem diz por quê.
-- Reinspeções sem estab_id ficam fora, como manda a D4.
CREATE VIEW reinspecoes_origem AS
WITH com_anterior AS (
    SELECT
        inspection_id,
        estab_id,
        data_inspecao,
        tipo_inspecao,
        resultado,
        dentro_janela,
        possivel_duplicata,
        LAST_VALUE(CASE WHEN avaliou_condicoes THEN inspection_id END IGNORE NULLS) OVER (
            PARTITION BY estab_id
            ORDER BY data_inspecao, inspection_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ) AS id_conclusiva_anterior
    FROM inspecoes
    WHERE estab_id IS NOT NULL
),
reinspecoes AS (
    SELECT
        r.*,
        a.data_inspecao                   AS data_conclusiva_anterior,
        a.resultado                       AS resultado_conclusiva_anterior,
        r.data_inspecao - a.data_inspecao AS dias_desde_conclusiva,
        p.n_dias
    FROM com_anterior AS r
    LEFT JOIN inspecoes AS a
      ON a.inspection_id = r.id_conclusiva_anterior
    CROSS JOIN parametros_d6 AS p
    WHERE r.tipo_inspecao = 'Reinspeção'
)
SELECT
    inspection_id,
    estab_id,
    data_inspecao,
    resultado,
    dentro_janela,
    possivel_duplicata,
    CASE WHEN motivo IS NULL THEN id_conclusiva_anterior END        AS id_origem,
    CASE WHEN motivo IS NULL THEN data_conclusiva_anterior END      AS data_origem,
    CASE WHEN motivo IS NULL THEN resultado_conclusiva_anterior END AS resultado_origem,
    CASE WHEN motivo IS NULL THEN dias_desde_conclusiva END         AS dias_desde_origem,
    motivo IS NOT NULL                                              AS origem_nao_identificada,
    motivo                                                          AS motivo_sem_origem
FROM (
    SELECT
        *,
        CASE
            WHEN id_conclusiva_anterior IS NULL
                THEN 'sem conclusiva anterior'
            WHEN resultado_conclusiva_anterior NOT IN ('Fail', 'Pass w/ Conditions')
                THEN 'anterior foi Pass'
            WHEN dias_desde_conclusiva > n_dias
                THEN 'anterior a mais de N dias'
        END AS motivo
    FROM reinspecoes
) AS classificadas;
