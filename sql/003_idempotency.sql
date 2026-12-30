-- Idempotence : chaque événement (ex. "ticket:2:new") n'est traité qu'une seule fois.
-- La clé primaire garantit l'unicité, même si deux webhooks arrivent en même temps.
CREATE TABLE IF NOT EXISTS processed_events (
    event_key      text        PRIMARY KEY,
    glpi_ticket_id integer     NOT NULL,
    processed_at   timestamptz NOT NULL DEFAULT now()
);

-- Les tickets déjà traités avant cette étape sont marqués comme tels :
-- les rejouer ne doit plus déclencher de nouveau traitement.
INSERT INTO processed_events (event_key, glpi_ticket_id, processed_at)
SELECT 'ticket:' || glpi_ticket_id || ':new', glpi_ticket_id, MIN(created_at)
FROM agent_decisions
GROUP BY glpi_ticket_id
ON CONFLICT (event_key) DO NOTHING;

GRANT SELECT ON processed_events TO metabase_reader;