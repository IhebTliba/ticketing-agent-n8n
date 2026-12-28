-- Schéma de l'agent de ticketing
-- Chaque décision de l'agent est tracée, pour l'audit et les mesures.

-- 1. Journal des décisions de l'agent
CREATE TABLE IF NOT EXISTS agent_decisions (
    id                 BIGSERIAL PRIMARY KEY,
    glpi_ticket_id     INTEGER       NOT NULL,
    ticket_title       TEXT,
    category           TEXT          NOT NULL
        CHECK (category IN ('panne_frigo', 'panne_automate', 'rupture_stock',
                            'livraison', 'paiement', 'autre')),
    priority           SMALLINT      NOT NULL CHECK (priority BETWEEN 1 AND 5),
    confidence         NUMERIC(3,2)  NOT NULL CHECK (confidence BETWEEN 0 AND 1),
    reasoning          TEXT,
    decision           TEXT          NOT NULL
        CHECK (decision IN ('auto_applied', 'escalated', 'error')),
    escalation_reason  TEXT,
    llm_model          TEXT          NOT NULL,
    latency_ms         INTEGER,
    tokens_in          INTEGER,
    tokens_out         INTEGER,
    raw_llm_response   JSONB,
    created_at         TIMESTAMPTZ   NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_decisions_ticket  ON agent_decisions (glpi_ticket_id);
CREATE INDEX IF NOT EXISTS idx_decisions_created ON agent_decisions (created_at);

-- 2. Relances et clôtures automatiques
CREATE TABLE IF NOT EXISTS ticket_followups (
    id              BIGSERIAL PRIMARY KEY,
    glpi_ticket_id  INTEGER      NOT NULL,
    action          TEXT         NOT NULL
        CHECK (action IN ('reminder_sent', 'auto_closed', 'escalated_stale')),
    message         TEXT,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_followups_ticket ON ticket_followups (glpi_ticket_id);

-- 3. Jeu d'évaluation : tickets annotés par un humain (la bonne réponse)
CREATE TABLE IF NOT EXISTS eval_dataset (
    id                 SERIAL PRIMARY KEY,
    title              TEXT      NOT NULL,
    content            TEXT      NOT NULL,
    expected_category  TEXT      NOT NULL
        CHECK (expected_category IN ('panne_frigo', 'panne_automate', 'rupture_stock',
                                     'livraison', 'paiement', 'autre')),
    expected_priority  SMALLINT  NOT NULL CHECK (expected_priority BETWEEN 1 AND 5)
);