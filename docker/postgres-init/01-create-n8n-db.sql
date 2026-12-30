-- Execute une seule fois, au premier demarrage de PostgreSQL.
-- La base ticketing est creee automatiquement via POSTGRES_DB.
-- On cree ici une base separee pour les donnees internes de n8n.
CREATE DATABASE n8n;
CREATE DATABASE metabase;