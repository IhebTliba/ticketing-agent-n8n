<?php
// GLPI 12 bloque par defaut les appels vers les reseaux prives (protection SSRF).
// n8n tourne dans le reseau Docker (prive) : on autorise donc les webhooks
// a l'atteindre. On garde les deux autorisations par defaut (Agent, Auth).
define('GLPI_SERVERSIDE_URL_ALLOWED_PRIVATE_NETWORKS_CONTEXTS', [
    \Agent::class,
    \Auth::class,
    \Webhook::class,
]);