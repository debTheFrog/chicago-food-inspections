-- =============================================================
-- 01_tabelas.sql
-- Objetivo: declarar as tabelas do banco, com tipos e chaves, e
--           preenchê-las a partir das bases limpas.
-- Entrada:  inspecoes_r e violacoes_r, data frames que o
--           R/04_banco.R entrega ao DuckDB antes de rodar este arquivo
-- Saída:    tabelas itens_violacao, estabelecimentos, inspecoes e
--           violacoes
-- Regra:    as tabelas são declaradas ANTES de receber os dados. Assim
--           o próprio banco recusa ID repetido (PRIMARY KEY), violação
--           sem inspeção (REFERENCES) e valor impossível (CHECK)
-- Obs.:     o R/04_banco.R remove os comentários (--) e separa os
--           comandos pelo ponto e vírgula do fim de cada um
-- =============================================================


-- ---- 1. Catálogo de violações (D1) ---------------------------
-- A descrição depende só do número (o 03 verificou: cada número tem
-- uma única descrição). Guardá-la em cada uma das 504 mil observações
-- seria redundância, por isso ela fica aqui, uma vez por item
-- (normalização, 3ª forma normal).
CREATE TABLE itens_violacao (
    numero     INTEGER PRIMARY KEY CHECK (numero BETWEEN 1 AND 64),
    descricao  VARCHAR NOT NULL
);

INSERT INTO itens_violacao
SELECT DISTINCT numero, descricao
FROM violacoes_r
ORDER BY numero;


-- ---- 2. Estabelecimentos (D4) --------------------------------
-- Uma linha por licença válida. Tabela só descritiva: as análises por
-- grupo usam as colunas da própria inspeção, nunca as desta tabela.
-- Nome e endereço vêm da inspeção mais recente, porque 2,6% das
-- licenças aparecem com mais de um nome. Empate de data: maior ID.
CREATE TABLE estabelecimentos (
    estab_id                VARCHAR PRIMARY KEY,
    nome                    VARCHAR,
    endereco                VARCHAR,
    primeira_inspecao       DATE    NOT NULL,
    ultima_inspecao         DATE    NOT NULL,
    n_inspecoes             INTEGER NOT NULL,
    licenca_multi_endereco  BOOLEAN NOT NULL
);

INSERT INTO estabelecimentos
WITH resumo AS (
    SELECT
        estab_id,
        MIN(data_inspecao)           AS primeira_inspecao,
        MAX(data_inspecao)           AS ultima_inspecao,
        COUNT(*)                     AS n_inspecoes,
        BOOL_OR(licenca_multi_endereco) AS licenca_multi_endereco
    FROM inspecoes_r
    WHERE estab_id IS NOT NULL
    GROUP BY estab_id
),
mais_recente AS (
    SELECT
        estab_id,
        dba_name AS nome,
        address  AS endereco,
        ROW_NUMBER() OVER (
            PARTITION BY estab_id
            ORDER BY data_inspecao DESC, inspection_id DESC
        ) AS posicao
    FROM inspecoes_r
    WHERE estab_id IS NOT NULL
)
SELECT
    r.estab_id,
    m.nome,
    m.endereco,
    r.primeira_inspecao,
    r.ultima_inspecao,
    r.n_inspecoes,
    r.licenca_multi_endereco
FROM resumo AS r
JOIN mais_recente AS m
  ON m.estab_id = r.estab_id
 AND m.posicao = 1;


-- ---- 3. Inspeções --------------------------------------------
-- Uma linha por inspeção, com todas as colunas do 02_limpar.R.
-- estab_id aceita NULL: são as inspeções sem licença válida (D4).
CREATE TABLE inspecoes (
    inspection_id           INTEGER PRIMARY KEY,
    estab_id                VARCHAR REFERENCES estabelecimentos (estab_id),
    license_number          VARCHAR,
    dba_name                VARCHAR,
    aka_name                VARCHAR,
    address                 VARCHAR,
    city                    VARCHAR,
    state                   VARCHAR,
    zip                     VARCHAR,
    latitude                DOUBLE,
    longitude               DOUBLE,
    facility_type           VARCHAR,
    grupo_estabelecimento   VARCHAR NOT NULL,
    risk                    VARCHAR,
    risco                   VARCHAR NOT NULL,
    data_inspecao           DATE    NOT NULL,
    periodo                 VARCHAR NOT NULL CHECK (periodo IN ('pre_2018', 'pos_2018')),
    mes_incompleto          BOOLEAN NOT NULL,
    dentro_janela           BOOLEAN NOT NULL,
    inspection_type         VARCHAR,
    tipo_inspecao           VARCHAR NOT NULL,
    suspeita_intoxicacao    BOOLEAN NOT NULL,
    resultado               VARCHAR NOT NULL,
    avaliou_condicoes       BOOLEAN NOT NULL,
    reprovou                INTEGER CHECK (reprovou IN (0, 1)),
    nao_conforme            INTEGER CHECK (nao_conforme IN (0, 1)),
    violations              VARCHAR,
    n_violacoes             INTEGER CHECK (n_violacoes >= 0),
    fail_sem_violacao       BOOLEAN NOT NULL,
    licenca_multi_endereco  BOOLEAN,
    possivel_duplicata      BOOLEAN NOT NULL
);

-- BY NAME: as colunas são casadas pelo nome, não pela posição. Se o
-- 02_limpar.R ganhar uma coluna que a tabela não conhece, o INSERT
-- dá erro em vez de encaixar o dado na coluna errada.
INSERT INTO inspecoes BY NAME
SELECT * FROM inspecoes_r;


-- ---- 4. Violações (D7) ---------------------------------------
-- Uma linha por observação registrada (03_separar_violacoes.R).
-- A chave é inspeção + ordem, porque o mesmo número pode aparecer
-- mais de uma vez na mesma inspeção.
CREATE TABLE violacoes (
    inspection_id  INTEGER NOT NULL REFERENCES inspecoes (inspection_id),
    ordem          INTEGER NOT NULL,
    numero         INTEGER NOT NULL REFERENCES itens_violacao (numero),
    comentario     VARCHAR,
    PRIMARY KEY (inspection_id, ordem)
);

INSERT INTO violacoes
SELECT inspection_id, ordem, numero, comentario
FROM violacoes_r;
