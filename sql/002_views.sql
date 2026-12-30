-- Une ligne par ticket : la décision la plus récente, avec un repère "LLM indisponible".
-- Sert de source à tous les tableaux de bord (Metabase).
CREATE OR REPLACE VIEW v_ticket_decisions AS
SELECT DISTINCT ON (glpi_ticket_id)
       glpi_ticket_id,
       ticket_title,
       category,
       priority,
       confidence,
       decision,
       escalation_reason,
       COALESCE(escalation_reason, '') LIKE '%LLM indisponible%' AS llm_down,
       latency_ms,
       tokens_in,
       tokens_out,
       llm_model,
       created_at
FROM agent_decisions
ORDER BY glpi_ticket_id, id DESC;

GRANT SELECT ON v_ticket_decisions TO metabase_reader;