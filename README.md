# Reprint

Zentrale Laborplattform mit **Livebook als einziger Weboberfläche**. PostgreSQL,
Plattform-API sowie Python- und Rust-Worker laufen in getrennten Rootless-Podman-Containern.

## Start

Voraussetzungen: Podman, Python 3 und Make. Ohne `sudo` im Projektordner ausführen:

```sh
make init       # Zugangsdaten erzeugen, falls .env fehlt
make build      # Images bauen; bei Erstinstallation oder Codeänderungen
make up         # vorhandene Container starten
make simulator  # optionaler Geräte-Simulator
make status
```

Livebook: http://localhost:8080 — Passwort anzeigen:

```sh
sed -n 's/^LIVEBOOK_PASSWORD=//p' .env
```

Nach einem neuen Build: `make restart` ersetzt die Container und erhält die
Daten-Volumes. Den optionalen Simulator danach mit `make simulator` starten.
`make down` stoppt die Container. `make up` baut keine Images und ersetzt keine Container.

## Aktuelle Notebooks

- `02_rust_code.livemd`: native Rust-Zellen und ihre Grenzen.
- `03_platform.livemd`: bestehende Geräte, Modulausführungspläne und Ergebnisse ansehen.
- `06_antraege.livemd`: Versuchspläne mit Faktoren, Wiederholungen und Vorschau verwalten.

Vorlagen liegen in `notebooks/`. Livebook speichert bearbeitete Kopien im Volume
`reprint-livebook`. Beim Start werden nur fehlende Vorlagen kopiert; bestehende
Notebooks werden nicht überschrieben.

## Projektstruktur

- `livebook/`: Livebook-Build, notwendiger Rust-Sprachpatch und API-Bibliothek.
- `platform/`: Elixir-API, Ecto-Datenmodell und Migrationen.
- `modules/`: getrennte Python-/Rust-Beispielmodule mit einheitlichem JSON-Vertrag.
- `runner/`: Ausführung der Module und freier Rust-Zellen in Worker-Containern.
- `edge/`: ausgehender Statusagent für Linux-Pis/IPCs; keine Maschinensteuerung.
- `scripts/`: Containerverwaltung und Modul-Prüfsummen.
- `tests/`: Integrationstests gegen die laufenden Container.

Migrationen und Lockfiles gehören zum Projekt. Modulausführungspläne
und statistische Versuchspläne erfüllen unterschiedliche Aufgaben und bleiben
getrennt erhalten. Es gibt keine zusätzliche Startseite, keinen Gateway-Container
und keine alte Rust-Smart-Cell-Erweiterung.

## Tests und Wartung

```sh
make test       # legt Testdaten an; startet Worker, API und Datenbank zeitweise neu
make clean      # entfernt nur lokale Build-/Dependency-Caches
podman logs --tail 100 reprint-livebook
podman logs --tail 100 reprint-platform
curl -fsS http://localhost:4000/health
```

`make clean` lässt Images, Container, .env, .edge.env, Datenbank und gespeicherte
Notebooks unverändert. Lokale Mix-/Cargo-Aufrufe laden ihre Abhängigkeiten danach neu.

Die Entwicklungsdienste sind an 127.0.0.1 gebunden. Bei einem entfernten Server:

```sh
ssh -N -L 8080:127.0.0.1:8080 -L 8082:127.0.0.1:8082 -L 4000:127.0.0.1:4000 BENUTZER@SERVER
```

Livebook-Zugang erlaubt Codeausführung mit dem Plattform-Administrationsschlüssel;
der aktuelle Aufbau ist kein Mehrbenutzersystem mit getrennten Rollen. Ein echter
Pi, Nerves-Firmware, Firmwareupdates und Maschinenadapter sind noch nicht
hardwareseitig qualifiziert. Der Simulator ist ausschließlich ein Statustest.

## Neue Ubuntu-Maschine installieren

Das gesamte Projekt auf die neue Maschine kopieren. Für eine frische Installation
`.env`, `.edge.env`, Build-Caches und alte Logs nicht mitkopieren; das erzeugt neue
Zugangsdaten. Eine Migration bestehender Daten erfordert zusätzlich einen
PostgreSQL-Backup/Restore und die gespeicherten Livebook-Notebooks.

```sh
cd /pfad/zum/reprint
bash scripts/install-ubuntu.sh --native --simulator --test
source "$HOME/.config/reprint/env.sh"
```

Als normaler Benutzer ausführen, **nicht** das gesamte Skript mit sudo starten.
Es fragt für Ubuntu-Pakete und gegebenenfalls fehlende Rootless-ID-Bereiche nach sudo.
Zielsysteme: Ubuntu 24.04/26.04, amd64/arm64. Eine vollständige Neuinstallation auf
allen diesen Kombinationen wurde nicht durchgeführt. Der bestehende Stack wurde
auf Ubuntu 24.04 amd64 getestet.

- Ohne `--native`: nur Containerbetrieb; Erlang, Elixir und Rust sind in den Images.
- `--native`: zusätzlich Erlang/OTP 29.1, Elixir 1.20.5, Hex/Rebar, Rust/Cargo stable,
  Python venv/pip und Build-Werkzeuge auf dem Host.
- `--no-start`: nur Abhängigkeiten installieren; keine Images bauen oder Container starten.
- `--dry-run`: alle geplanten Schritte anzeigen, ohne Änderungen.
- `--test`: Integrationstests mit Testdaten und vorübergehenden Neustarts.

Der Livebook-Quellbuild kann beim ersten Mal länger dauern und mehrere GB
Speicherplatz benötigen. Es wird kein Host-PostgreSQL, kein Docker und kein
Nerves-Firmwarepaket installiert. Automatischer Start nach Host-Neustart ist
nicht Teil dieses Installers; manuell `make up` ausführen.

Installationsquellen: [Elixir/Erlang](https://elixir-lang.org/install.html/),
[Rustup](https://rust-lang.org/tools/install/),
[Podman über Ubuntu-Pakete](https://podman.io/docs/installation).
