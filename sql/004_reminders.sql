-- Relances des tickets qui stagnent : journal + protection contre les doublons.
CREATE TABLE IF NOT EXISTS ticket_reminders (
    id               bigserial   PRIMARY KEY,
    glpi_ticket_id   integer     NOT NULL,
    priority         smallint    NOT NULL CHECK (priority BETWEEN 1 AND 5),
    level            smallint    NOT NULL CHECK (level IN (1, 2)),  -- 1 = technicien, 2 = responsable
    last_activity_at timestamptz NOT NULL,   -- dernière activité HUMAINE sur le ticket
    sla_hours        numeric     NOT NULL,   -- délai accordé selon la priorité
    hours_inactive   numeric     NOT NULL,   -- inactivité constatée au moment de la relance
    sent_at          timestamptz NOT NULL DEFAULT now(),
    -- Une seule relance par niveau et par période d'inactivité :
    -- si un humain agit sur le ticket, last_activity_at change, et un nouveau cycle commence.
    UNIQUE (glpi_ticket_id, level, last_activity_at)
);

GRANT SELECT ON ticket_reminders TO metabase_reader;