-- Détection des anomalies du parc, par règles explicables.
-- Lue toutes les 5 minutes par le workflow n8n "03 - Surveillance du parc".
CREATE OR REPLACE VIEW v_fridge_anomalies AS
WITH recent AS (
    -- Les mesures des 30 dernières minutes, avec le seuil propre à chaque frigo
    SELECT t.fridge_id, t.measured_at, t.temperature_c, f.temp_max_c
    FROM fridge_telemetry t
    JOIN fridges f USING (fridge_id)
    WHERE t.measured_at > now() - interval '30 minutes'
),
too_hot AS (
    -- Règle 1 : au moins 80 % des mesures au-dessus du seuil, sur au moins 20 mesures
    SELECT fridge_id,
           temp_max_c,
           COUNT(*)                                   AS nb_mesures,
           AVG((temperature_c > temp_max_c)::int)     AS part_au_dessus,
           MAX(temperature_c)                         AS max_temperature_c
    FROM recent
    GROUP BY fridge_id, temp_max_c
    HAVING COUNT(*) >= 20
       AND AVG((temperature_c > temp_max_c)::int) >= 0.8
),
hot AS (
    -- Début de l'épisode : la première mesure après la dernière mesure encore sous le seuil
    SELECT h.*,
           (SELECT MIN(t.measured_at)
            FROM fridge_telemetry t
            WHERE t.fridge_id = h.fridge_id
              AND t.measured_at > COALESCE(
                    (SELECT MAX(o.measured_at)
                     FROM fridge_telemetry o
                     WHERE o.fridge_id = h.fridge_id
                       AND o.temperature_c <= h.temp_max_c),
                    '-infinity'::timestamptz)
           ) AS started_at
    FROM too_hot h
),
offline AS (
    -- Règle 2 : aucune mesure depuis plus de 15 minutes
    SELECT f.fridge_id, MAX(t.measured_at) AS last_seen
    FROM fridges f
    LEFT JOIN fridge_telemetry t
           ON t.fridge_id = f.fridge_id
          AND t.measured_at > now() - interval '1 day'
    GROUP BY f.fridge_id
    HAVING MAX(t.measured_at) IS NULL
        OR MAX(t.measured_at) < now() - interval '15 minutes'
)
SELECT fridge_id,
       'temperature_haute'::text AS alert_type,
       started_at,
       max_temperature_c,
       jsonb_build_object(
           'regle', 'au moins 80 % des mesures au-dessus du seuil pendant 30 min',
           'seuil_c', temp_max_c,
           'part_au_dessus', round(part_au_dessus, 2),
           'nb_mesures', nb_mesures) AS details
FROM hot
UNION ALL
SELECT fridge_id,
       'hors_ligne',
       COALESCE(last_seen, now() - interval '1 day'),
       NULL,
       jsonb_build_object(
           'regle', 'aucune mesure depuis plus de 15 min',
           'derniere_mesure', last_seen)
FROM offline;

GRANT SELECT ON v_fridge_anomalies TO metabase_reader;