-- Détection des anomalies du parc : 2 règles explicables + 1 détection statistique.
-- Remplace la vue de 006 (mêmes colonnes, une 3e règle en plus).
CREATE OR REPLACE VIEW v_fridge_anomalies AS
WITH recent AS (
    SELECT t.fridge_id, t.measured_at, t.temperature_c, f.temp_max_c
    FROM fridge_telemetry t
    JOIN fridges f USING (fridge_id)
    WHERE t.measured_at > now() - interval '30 minutes'
),
too_hot AS (
    -- Règle 1 : au moins 80 % des mesures au-dessus du seuil, sur au moins 20 mesures
    SELECT fridge_id, temp_max_c,
           COUNT(*)                               AS nb_mesures,
           AVG((temperature_c > temp_max_c)::int) AS part_au_dessus,
           MAX(temperature_c)                     AS max_temperature_c
    FROM recent
    GROUP BY fridge_id, temp_max_c
    HAVING COUNT(*) >= 20
       AND AVG((temperature_c > temp_max_c)::int) >= 0.8
),
hot AS (
    -- Début de l'épisode : première mesure AU-DESSUS du seuil après la dernière mesure
    -- encore sous le seuil AVANT la fenêtre de 30 min. Jamais vide : la règle 1 garantit
    -- qu'au moins 80 % des mesures de la fenêtre sont au-dessus.
    -- (Corrige le cas de la réparation : les dernières mesures repassent sous le seuil
    --  alors que la fenêtre de 30 min signale encore l'anomalie.)
    SELECT h.*,
           (SELECT MIN(t.measured_at)
            FROM fridge_telemetry t
            WHERE t.fridge_id = h.fridge_id
              AND t.temperature_c > h.temp_max_c
              AND t.measured_at > COALESCE(
                    (SELECT MAX(o.measured_at) FROM fridge_telemetry o
                     WHERE o.fridge_id = h.fridge_id
                       AND o.temperature_c <= h.temp_max_c
                       AND o.measured_at < now() - interval '30 minutes'),
                    '-infinity'::timestamptz)
           ) AS started_at
    FROM too_hot h
),
offline AS (
    -- Règle 2 : aucune mesure depuis plus de 15 minutes
    SELECT f.fridge_id, MAX(t.measured_at) AS last_seen
    FROM fridges f
    LEFT JOIN fridge_telemetry t
           ON t.fridge_id = f.fridge_id AND t.measured_at > now() - interval '1 day'
    GROUP BY f.fridge_id
    HAVING MAX(t.measured_at) IS NULL OR MAX(t.measured_at) < now() - interval '15 minutes'
),
baseline AS (
    -- L'habitude de chaque frigo : 7 derniers jours, sans les 6 dernières heures
    SELECT fridge_id,
           AVG(temperature_c)    AS mean_c,
           STDDEV(temperature_c) AS std_c
    FROM fridge_telemetry
    WHERE measured_at BETWEEN now() - interval '7 days' AND now() - interval '6 hours'
    GROUP BY fridge_id
    HAVING COUNT(*) >= 1000                        -- au moins ~17 h d'historique pour que l'habitude soit fiable
),
last_hour AS (
    -- Le niveau récent : médiane de la dernière heure (insensible aux mesures isolées)
    SELECT t.fridge_id,
           f.temp_max_c,
           COUNT(*)                                                   AS nb_mesures,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY t.temperature_c) AS median_c,
           MAX(t.temperature_c)                                       AS max_temperature_c
    FROM fridge_telemetry t
    JOIN fridges f USING (fridge_id)
    WHERE t.measured_at > now() - interval '60 minutes'
    GROUP BY t.fridge_id, f.temp_max_c
    HAVING COUNT(*) >= 45                          -- au moins 45 mesures sur 60 minutes
),
drift AS (
    -- Règle 3 : écart d'au moins 3 écarts-types à l'habitude, tout en restant sous le seuil
    SELECT l.fridge_id, l.max_temperature_c, l.median_c, b.mean_c, b.std_c,
           (l.median_c - b.mean_c) / NULLIF(b.std_c, 0) AS z_score
    FROM last_hour l
    JOIN baseline b USING (fridge_id)
    WHERE l.median_c <= l.temp_max_c
      AND (l.median_c - b.mean_c) / NULLIF(b.std_c, 0) >= 3
)
SELECT fridge_id, 'temperature_haute'::text AS alert_type, started_at, max_temperature_c,
       jsonb_build_object('regle', 'au moins 80 % des mesures au-dessus du seuil pendant 30 min',
                          'seuil_c', temp_max_c, 'part_au_dessus', round(part_au_dessus, 2),
                          'nb_mesures', nb_mesures) AS details
FROM hot
UNION ALL
SELECT fridge_id, 'hors_ligne', COALESCE(last_seen, now() - interval '1 day'), NULL,
       jsonb_build_object('regle', 'aucune mesure depuis plus de 15 min', 'derniere_mesure', last_seen)
FROM offline
UNION ALL
SELECT fridge_id, 'anomalie_statistique', now() - interval '60 minutes', max_temperature_c,
       jsonb_build_object('regle', 'médiane de la dernière heure à plus de 3 écarts-types de l''habitude',
                          'mediane_derniere_heure_c', round(median_c::numeric, 1),
                          'habitude_c', round(mean_c, 1),
                          'ecart_type_c', round(std_c, 2),
                          'z_score', round(z_score::numeric, 1))
FROM drift;

GRANT SELECT ON v_fridge_anomalies TO metabase_reader;