-- Parc de frigos connectés : inventaire, télémétrie et alertes.

-- 1. Le parc
CREATE TABLE IF NOT EXISTS fridges (
    fridge_id    text    PRIMARY KEY,                 -- ex. 'FR-03'
    site         text    NOT NULL,                    -- où est installé le frigo
    product_type text    NOT NULL,                    -- ce qu'il contient
    temp_min_c   numeric NOT NULL DEFAULT 2,          -- plage de conservation autorisée
    temp_max_c   numeric NOT NULL DEFAULT 7,
    CHECK (temp_min_c < temp_max_c)
);

-- 2. Les mesures (une par frigo et par minute)
CREATE TABLE IF NOT EXISTS fridge_telemetry (
    fridge_id     text         NOT NULL REFERENCES fridges (fridge_id),
    measured_at   timestamptz  NOT NULL,
    temperature_c numeric(4,1) NOT NULL,
    door_open     boolean      NOT NULL DEFAULT false,
    PRIMARY KEY (fridge_id, measured_at)              -- une même mesure renvoyée deux fois est ignorée
);
CREATE INDEX IF NOT EXISTS fridge_telemetry_time ON fridge_telemetry (measured_at);

-- 3. Les alertes (un épisode = une alerte, avec un début et une fin)
CREATE TABLE IF NOT EXISTS fridge_alerts (
    alert_id          bigserial    PRIMARY KEY,
    fridge_id         text         NOT NULL REFERENCES fridges (fridge_id),
    alert_type        text         NOT NULL CHECK (alert_type IN ('temperature_haute', 'hors_ligne', 'anomalie_statistique')),
    started_at        timestamptz  NOT NULL,          -- début du problème
    detected_at       timestamptz  NOT NULL DEFAULT now(),
    resolved_at       timestamptz,                    -- vide tant que le problème dure
    max_temperature_c numeric(4,1),
    glpi_ticket_id    integer,                        -- le ticket créé dans GLPI
    details           jsonb
);
-- Idempotence : une seule alerte OUVERTE par frigo et par type d'alerte
CREATE UNIQUE INDEX IF NOT EXISTS fridge_alerts_one_open
    ON fridge_alerts (fridge_id, alert_type) WHERE resolved_at IS NULL;

-- 4. Le parc de démonstration : 10 frigos fictifs
INSERT INTO fridges (fridge_id, site, product_type, temp_min_c, temp_max_c) VALUES
    ('FR-01', 'Paris La Défense - Tour A, hall',       'Sandwichs et salades', 2, 4),
    ('FR-02', 'Paris La Défense - Tour A, 12e étage',  'Boissons',             2, 8),
    ('FR-03', 'Lyon Part-Dieu - Accueil',              'Plats cuisinés',       2, 4),
    ('FR-04', 'Lyon Part-Dieu - Cafétéria',            'Produits laitiers',    2, 6),
    ('FR-05', 'Lille Euralille - Open space',          'Sandwichs et salades', 2, 4),
    ('FR-06', 'Nantes - Campus, bâtiment B',           'Boissons',             2, 8),
    ('FR-07', 'Bordeaux - Siège, rez-de-chaussée',     'Desserts',             2, 6),
    ('FR-08', 'Toulouse - Technopole, hall',           'Plats cuisinés',       2, 4),
    ('FR-09', 'Marseille - Euroméditerranée',          'Sandwichs et salades', 2, 4),
    ('FR-10', 'Strasbourg - Centre d''affaires',       'Produits laitiers',    2, 6)
ON CONFLICT (fridge_id) DO UPDATE SET
    site         = EXCLUDED.site,
    product_type = EXCLUDED.product_type,
    temp_min_c   = EXCLUDED.temp_min_c,
    temp_max_c   = EXCLUDED.temp_max_c;

GRANT SELECT ON fridges, fridge_telemetry, fridge_alerts TO metabase_reader;