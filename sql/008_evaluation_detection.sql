-- Évaluation de la détection : compare les alertes ouvertes à la vérité terrain du simulateur.
CREATE OR REPLACE VIEW v_detection_evaluation AS
SELECT s.fridge_id,
       s.description,
       s.should_alert                          AS alerte_attendue,
       a.alert_type                            AS alerte_obtenue,
       CASE
           WHEN s.should_alert     AND a.alert_id IS NOT NULL THEN 'panne trouvée'
           WHEN s.should_alert     AND a.alert_id IS NULL     THEN 'panne manquée'
           WHEN NOT s.should_alert AND a.alert_id IS NOT NULL THEN 'fausse alerte'
           ELSE 'piège évité'
       END                                     AS verdict
FROM simulation_scenarios s
LEFT JOIN fridge_alerts a
       ON a.fridge_id = s.fridge_id
      AND a.detected_at >= s.started_at
      -- pour une vraie panne, le TYPE d'alerte doit être le bon ; pour un piège, toute alerte est une erreur
      AND (NOT s.should_alert OR a.alert_type = s.scenario);

GRANT SELECT ON v_detection_evaluation TO metabase_reader;