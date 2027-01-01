"""
Simulateur de télémétrie pour un parc de 10 frigos connectés.

Deux commandes :
    python simulation/telemetry_simulator.py seed
        Efface la télémétrie et les alertes, génère 7 jours d'historique normal (une mesure par minute et par frigo),
        puis place 5 scénarios dans les dernières heures. Enregistre la "vérité terrain" dans simulation_scenarios.
    python simulation/telemetry_simulator.py live [--repair FR-03 FR-09] [--interval 60]
        Ajoute une mesure par frigo à chaque intervalle, comme de vrais boîtiers.
        Les frigos en panne le restent, sauf ceux passés à --repair (pour tester le retour à la normale).

Les scénarios (vérité terrain), avec ce que la détection DOIT faire :
    FR-03  panne du compresseur : la température monte jusqu'à 12 °C et y reste    -> alerte temperature_haute
    FR-09  boîtier hors ligne : plus aucune mesure depuis 25 minutes                -> alerte hors_ligne
    FR-10  dérive lente : 4,9 °C au lieu de 3,8 °C habituels, sous le seuil de 6 °C -> alerte anomalie_statistique
    FR-07  porte restée ouverte 12 minutes, puis retour à la normale                -> AUCUNE alerte (pas une panne)
    FR-05  mesure aberrante isolée à 25 °C (capteur)                                -> AUCUNE alerte (pas une panne)
"""
import argparse
import math
import random
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import psycopg
from dotenv import dotenv_values

sys.stdout.reconfigure(encoding="utf-8")

ROOT = Path(__file__).resolve().parent.parent
ENV = dotenv_values(ROOT / ".env")
HISTORY_DAYS = 7
BROKEN_BY_DEFAULT = {"FR-03", "FR-09", "FR-10"}   # pannes encore en cours en mode live


def connect() -> psycopg.Connection:
    return psycopg.connect(
        host=ENV.get("POSTGRES_HOST") or "127.0.0.1",   # 127.0.0.1 et non localhost : évite 2 s de délai IPv6 sous Windows
        port=int(ENV.get("POSTGRES_PORT") or 5432),
        dbname=ENV["POSTGRES_DB"],
        user=ENV["POSTGRES_USER"],
        password=ENV["POSTGRES_PASSWORD"],
    )


def load_fridges(conn) -> dict:
    rows = conn.execute("SELECT fridge_id, temp_min_c, temp_max_c FROM fridges ORDER BY fridge_id").fetchall()
    # Température habituelle : un peu sous le milieu de la plage autorisée, propre à chaque frigo
    return {fid: {"min": float(lo), "max": float(hi), "normal": round(float(lo) + (float(hi) - float(lo)) * 0.45, 1)}
            for fid, lo, hi in rows}


def normal_temperature(fridge: dict, ts: datetime, rng: random.Random) -> tuple[float, bool]:
    """Comportement normal : cycle du compresseur, ouvertures de porte à l'heure du déjeuner, bruit du capteur."""
    cycle = 0.35 * math.sin(2 * math.pi * (ts.timestamp() / 60) / 40)        # cycle de 40 minutes
    local_hour = (ts + timedelta(hours=1)).hour                                # heure de Paris (hiver)
    lunch = ts.weekday() < 5 and 12 <= local_hour < 14
    door = lunch and rng.random() < 0.08                                        # ~8 % des minutes du déjeuner
    temp = fridge["normal"] + cycle + (0.8 if door else 0) + rng.gauss(0, 0.15)
    return round(temp, 1), door


def scenario_temperature(fid: str, fridge: dict, ts: datetime, now: datetime, base: float) -> float | None:
    """Température modifiée par un scénario de panne, ou None si aucun scénario ne s'applique."""
    minutes_ago = (now - ts).total_seconds() / 60
    if fid == "FR-03" and minutes_ago <= 50:                                   # panne depuis 50 min
        return round(min(12.0, fridge["normal"] + 0.25 * (50 - minutes_ago)), 1)
    if fid == "FR-07" and 78 <= minutes_ago <= 90:                             # porte ouverte 12 min, il y a 1 h 30
        return round(base + 0.35 * (90 - minutes_ago), 1)
    if fid == "FR-05" and 40 <= minutes_ago < 41:                              # une seule mesure aberrante
        return 25.0
    if fid == "FR-10" and minutes_ago <= 180:                                  # dérive sur les 3 dernières heures
        return round(base + 1.1 * min(1, (180 - minutes_ago) / 60), 1)
    return None


def ground_truth(now: datetime) -> list[tuple]:
    return [
        ("FR-03", "temperature_haute", now - timedelta(minutes=50), None, True, "Panne du compresseur"),
        ("FR-09", "hors_ligne", now - timedelta(minutes=25), None, True, "Boîtier hors ligne"),
        ("FR-10", "anomalie_statistique", now - timedelta(minutes=180), None, True, "Dérive lente sous le seuil"),
        ("FR-07", "porte_ouverte", now - timedelta(minutes=90), now - timedelta(minutes=78), False, "Porte ouverte 12 min"),
        ("FR-05", "mesure_aberrante", now - timedelta(minutes=40), now - timedelta(minutes=39), False, "Mesure isolée à 25 °C"),
    ]


def seed() -> None:
    rng = random.Random(42)                                                    # mêmes données à chaque exécution
    now = datetime.now(timezone.utc).replace(second=0, microsecond=0)
    start = now - timedelta(days=HISTORY_DAYS)
    with connect() as conn:
        fridges = load_fridges(conn)
        conn.execute("""CREATE TABLE IF NOT EXISTS simulation_scenarios (
                            fridge_id text NOT NULL, scenario text NOT NULL, started_at timestamptz NOT NULL,
                            ended_at timestamptz, should_alert boolean NOT NULL, description text NOT NULL)""")
        conn.execute("GRANT SELECT ON simulation_scenarios TO metabase_reader")
        conn.execute("TRUNCATE fridge_alerts, fridge_telemetry, simulation_scenarios")
        rows = 0
        with conn.cursor().copy("COPY fridge_telemetry (fridge_id, measured_at, temperature_c, door_open) FROM STDIN") as copy:
            ts = start
            while ts <= now:
                for fid, fridge in fridges.items():
                    if fid == "FR-09" and ts > now - timedelta(minutes=25):    # hors ligne : aucune mesure
                        continue
                    temp, door = normal_temperature(fridge, ts, rng)
                    forced = scenario_temperature(fid, fridge, ts, now, temp)
                    copy.write_row((fid, ts, forced if forced is not None else temp, door or fid == "FR-07" and forced is not None))
                    rows += 1
                ts += timedelta(minutes=1)
        conn.cursor().executemany("INSERT INTO simulation_scenarios VALUES (%s, %s, %s, %s, %s, %s)", ground_truth(now))
    print(f"{rows} mesures générées ({HISTORY_DAYS} jours x {len(fridges)} frigos) et 5 scénarios enregistrés.")


def live(repaired: set[str], interval: int) -> None:
    rng = random.Random()
    broken = BROKEN_BY_DEFAULT - repaired
    print(f"Mode temps réel : une mesure par frigo toutes les {interval} s. En panne : {sorted(broken) or 'aucun'}. Ctrl + C pour arrêter.")
    with connect() as conn:
        fridges = load_fridges(conn)
        while True:
            now = datetime.now(timezone.utc).replace(microsecond=0)
            sent = 0
            for fid, fridge in fridges.items():
                if fid == "FR-09" and fid in broken:                           # toujours hors ligne
                    continue
                temp, door = normal_temperature(fridge, now, rng)
                if fid == "FR-03" and fid in broken:
                    temp = round(12.0 + rng.gauss(0, 0.2), 1)
                if fid == "FR-10" and fid in broken:
                    temp = round(temp + 1.1, 1)
                conn.execute("INSERT INTO fridge_telemetry VALUES (%s, %s, %s, %s) ON CONFLICT DO NOTHING",
                             (fid, now, temp, door))
                sent += 1
            conn.commit()
            print(f"{now:%H:%M:%S} UTC : {sent} mesures envoyées")
            time.sleep(interval)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Simulateur de télémétrie des frigos connectés")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("seed", help="Historique de 7 jours et scénarios de panne")
    live_parser = sub.add_parser("live", help="Mesures en temps réel")
    live_parser.add_argument("--repair", nargs="*", default=[], help="Frigos réparés, ex. --repair FR-03 FR-09")
    live_parser.add_argument("--interval", type=int, default=60, help="Secondes entre deux envois")
    args = parser.parse_args()
    if args.command == "seed":
        seed()
    else:
        live(set(args.repair), args.interval)
