# Arc Seuil

[Français](README.md) · **English**

Arc Seuil is an open-source **visitor management** web application for corporate receptions. It covers the tablet
kiosk, pre-registration of visits with real calendar invitations, badges, live on-site presence, the evacuation list
and parcels. Several entities (companies of a group, tenants of a shared building) share a single instance, and their
data stay strictly isolated.

This repository holds **Arc Seuil Community**: the self-hosted edition, licensed under AGPL-3.0, built on Ruby on
Rails and MySQL. It installs with Docker and a **web installation wizard**, without typing a single Rails command.

---

## Contents

1. [At a glance](#at-a-glance)
2. [Features](#features)
3. [What's new in V2](#whats-new-in-v2)
4. [Installation](#installation)
5. [First steps after installation](#first-steps-after-installation)
6. [How it works](#how-it-works)
7. [Architecture](#architecture)
8. [Operations](#operations)
9. [Updating](#updating)
10. [Backup and restore](#backup-and-restore)
11. [Security](#security)
12. [Development and tests](#development-and-tests)
13. [Contributing](#contributing)
14. [Documentation](#documentation)
15. [Licence](#licence)

---

## At a glance

| | |
|---|---|
| **For** | Reception, hosts, security staff and administrators of one or more entities |
| **Screens** | Tablet kiosk (`/kiosk`), back office (`/app`), visitor pages (`/visit/…`), public API (`/api/v1`) |
| **Languages** | French, German and English, in the interface, the e-mails and the PDFs. Adding a language only takes its translation files |
| **Stack** | Ruby 3.4 · Rails 8.1 · MySQL 8.4 LTS · Vue 3 + TypeScript (Vite) · Solid Queue, Solid Cache and Solid Cable on MySQL (no Redis) · Docker Compose |
| **Hosting** | Your own server, behind your HTTPS reverse proxy. No third-party service is required |
| **Tablets** | iPad on iPadOS 17.2 or later (Safari), installed as an app and locked with Guided Access |
| **Licence** | AGPL-3.0 |

---

## Features

### Reception kiosk (tablet)

- **Expected visitors check in** with the QR code of their invitation or with their **exact e-mail address**. The kiosk
  never offers a list of visitor names or autocompletion: nobody can find out who is expected by typing three letters.
- **"I have been here before"**: the visitor types their e-mail and confirms "Yes, that's me". Their details are reused.
  They only sign again when a document is due: never signed, changed since, or signature expired.
- **Walk-in visitors**: they pick the person they are visiting by name (host search), then follow the journey of
  their visitor type.
- **Journey per visitor type**, designed in the back office: form, policy to read and sign with a finger, safety
  video, points to confirm, photo, choice of host, guest Wi-Fi, badge label.
- **Greeting by name** on arrival and departure ("Hello Ms Exempla"), to check it is the right person.
- **Departure** with the exit QR code or the e-mail. The kiosk reminds the visitor to return the badge and gives its
  number.
- **Continue on your phone**: a single-use QR code (10 minutes) opens the same journey on the visitor's phone.
- **No visible countdown**. The kiosk quietly returns to its home screen after 5 minutes of inactivity. It keeps no
  visitor data: its responses are never cached.
- **Offline**: the tablet shows a waiting page and resumes by itself as soon as the network returns. A tablet picks
  up a newly published configuration when it returns to its home screen, never while a visitor is using it.

### Visits and invitations

- **Pre-registration** by the host or the reception: single visitors or groups, recurring visits, file import,
  custom fields per type, address book with prefix search on encrypted data.
- **The invitation is a real calendar appointment** (iCalendar `METHOD:REQUEST`): it lands in the visitor's Outlook
  or Google calendar, with the date, place, host, check-in QR code and access details.
- **Pre-registration from Outlook**: a meeting invitation sent to the dedicated Arc Seuil mailbox becomes a visit
  proposal, which the host confirms. The meeting organiser must be a staff member known to Arc Seuil, otherwise the
  invitation is ignored.
- **Visitor link** (configurable per entity): read and sign the policy before the visit, answer the questionnaire,
  opt in to an **SMS reminder**, add the **Apple Wallet or Google Wallet pass**, cancel.
- **Reminders**: e-mail, and SMS the day before if the visitor opted in. The scheduled reminder (with the time it will
  be sent), or the reason there is none, is visible in the "Deliveries" screen.
- **Approval** of visits for the types that require it, by the host's manager or an authorised role, under the
  four-eyes principle: neither the host nor the requester can approve.
- **Changes and cancellations** notify the visitor (the appointment is updated in their calendar). A visit dated on
  a past day is flagged while it is entered, and the server refuses to move a visit into the past.

### Reception and presence

- **Daily register** and **"On site"** view in real time (WebSocket, with automatic fallback to polling).
- **Badges**: as each entity chooses, a **badge number** typed by the reception, or a connected access control
  system (dormakaba Exos 9300 connector). The number shows in the register, on the emergency list and at departure.
- **Badge labels** printed from the browser or by a label printer.
- **Guest Wi-Fi**: passphrase of the day, or personal access sent by e-mail or SMS.
- **Automatic check-out** at the set time, **no-shows** marked at the end of the day, **overstay** alerts.
- **Parcels**: reception, notice to the host (one e-mail, with reception copied), reminders, hand-over.

### Emergency and evacuation

- **Live evacuation list** per site: visitors on site and employees declared on the site, without clocking in.
- **Evacuation** started with a long press (real or drill), **roll call** at the assembly points on tablet or phone,
  closed with a confirmation.
- **PDF of the list** and **post-evacuation report**, with names in Latin, Greek, Cyrillic, Arabic and Hebrew script
  (right to left) or in ideographs. Ideographs print
  with the supplied Docker image, which embeds the font; for a manual installation, provide a CJK font
  (`SEUIL_PDF_CJK_FONT`), otherwise the character prints as "?" and this is flagged at the top of the PDF.
- **Encrypted offline copy** on the security workstations, readable when the server no longer answers.
- On a **shared site**, security sees the whole site while an evacuation is open, and only then.

### Tablet Studio and content

- **Graphical journey editor**: each visitor type has its journey, drawn as steps and branches. Add, drag, undo and
  redo, then publish.
- **Visual editor of the home screen**: simulated tablet in landscape or portrait, templates, blocks moved with the
  mouse, a finger or the keyboard. A "Text" block has its counter, and colours that are unreadable on the background
  are struck out with their reason.
- **Saving is not publishing**: publish now, after a delay, or at a chosen time, with an off-peak time suggested. The
  tablet only changes at the set time. A publication can be cancelled, or a previous version restored.
- **Word-like rich text editor** for every customisable text: policies, e-mails, privacy notice, safety
  instructions, site texts and Studio texts. Headings, lists, bold, italics, tables, images and variables (visitor,
  host, site…), in French, German and English.
- **PDF import** into an editor: text, headings, lists, tables and images are taken over and stay editable. The PDF
  and the result are shown side by side, with the share of text recovered and the areas to check. Nothing is
  replaced without confirmation.

### Administration

- **Entities, sites, visitor types, forms, versioned policies**, e-mail texts per language, entity settings:
  signature before the visit, Wallet pass, badge mode.
- **Roles**: four built-in roles (administrator, receptionist, security, host) and custom roles with fine-grained
  permissions. Assigned per person or per directory group, with no privilege escalation possible.
- **Directory**: Active Directory or LDAP synchronised every hour, with safeguards. **Single sign-on** with
  Microsoft Entra ID / OIDC or SAML. **Two-factor authentication** (TOTP).
- **Kiosks**: activation with a single-use code, monitoring, alert when a tablet goes silent, revocation, journey
  preview that creates nothing.
- **Statistics** without personal data, **scheduled exports** by e-mail, signed **webhooks**, **API tokens**.
- **Data retention** per entity, nightly purge with preview, **data subject requests** (access, erasure).
- **Watchlist** per entity, checked at pre-registration and at arrival, with the same response whether there is a
  match or not.

### Integrations

Each integration is an **adapter** chosen in the configuration. A domain that is not connected is set to `none` and
shown as such, never as connected.

| Domain | Connectors |
|---|---|
| Directory | LDAP, Active Directory, OIDC; `none` (local rescue accounts only) |
| Single sign-on | OIDC (including Microsoft Entra ID), SAML |
| Access control | dormakaba Exos 9300 (contract to be confirmed with the vendor), or a typed badge number |
| E-mail | SMTP, Microsoft 365, with a fallback transport; inbound invitation mailbox (IMAP) |
| SMS | SMS gateway (reminders, Wi-Fi) |
| Guest Wi-Fi | passphrase of the day (no connected system), UniFi (contract to be confirmed) |
| Printing | browser, label printer |
| Notifications | Microsoft Teams |
| Intranet | announcement of company visits (webhook) |
| Visitor pass | Apple Wallet, Google Wallet |

The settings of each connector are in [docs/installation.md](docs/installation.md) (in French).

---

## What's new in V2

V2 covers the eighteen requests that came from real use of version 1.0:

| # | Change |
|---|---|
| 1 | Employee clock-in leaves the kiosk. Employees declared on a site appear on the emergency list |
| 2 | "I have been here before": recognition by e-mail, with no new signature as long as nothing is due |
| 3 | No more visitor search by name at the kiosk: QR code or exact e-mail address. Host search by name stays |
| 4 | Greeting with title and name on arrival and departure |
| 5 | No more visible countdown; quiet return to the home screen after 5 minutes |
| 6 | The invitation is a real calendar appointment |
| 7 | Signing the policy before the visit: can be switched on per entity |
| 8 | Wallet pass: can be switched on per entity |
| 9 | SMS reminder: the scheduled reminder, or the reason there is none, is visible in the "Deliveries" screen |
| 10 | Demonstration data reworked |
| 11 | Parcels: a single e-mail, to the host, with reception copied |
| 12 | Buttons aligned with their fields across the back office |
| 13 | Badge: connected access control or badge number typed by the reception |
| 14 | Graphical editor of the kiosk journeys per visitor type |
| 15 | Word-like rich text editor for every customisable text |
| 16 | PDF import into the editor, layout taken over, result editable |
| 17 | Visual editor of the tablet home screen (drag and drop, simulated tablet) |
| 18 | Save, then publish: now, after a delay or at a chosen time, with an off-peak suggestion |

After delivery, V2 received finishing touches: a visit on a past day is flagged, the planned time of a reminder is
shown, and a refusal for too many attempts says how many minutes to wait, in the back office and the visitor
pages. Details in [CHANGELOG.md](CHANGELOG.md).

---

## Installation

### Requirements

- A Linux server (or macOS, or Windows with WSL2) with **Docker 24 or later and Compose v2**. No Ruby or Node is
  needed on the host.
- 2 GB of free memory and 5 GB of disk space.
- `bash` on the host for `bin/community-backup` and `bin/community-restore`.
- For production: a host name, an HTTPS reverse proxy (TLS 1.2 or later) and an SMTP server.
- For an existing MySQL server: a password of at least 32 characters for each of the two MySQL accounts
  (application and migration), never an example value; to generate one: `openssl rand -hex 32`.

### Installation with the wizard (recommended)

Installation works like WordPress: get the code, start the containers, and a web page guides you through the rest.
No Rails command to type.

```bash
git clone <repository-url> arc-seuil && cd arc-seuil
docker compose -f compose.community.yaml up -d
docker compose -f compose.community.yaml logs installer
```

`up -d` is the only command to type (image, secrets, database, wizard); `logs installer` shows the installation token.

Then open **http://localhost:8080/install** on the server, or through an SSH tunnel
(`ssh -L 8080:localhost:8080 server`). Paste the token and follow the screens. For a new token:
`docker compose -f compose.community.yaml restart installer`.

The screens:

| # | Screen | What you do |
|---|---|---|
| 1 | Installation token | Language (français, Deutsch, English) and the token read in the logs of the `installer` service |
| 2 | Database | "Bundled MySQL (recommended)", nothing to type, or "Existing MySQL server" (host, port, database, application account, migration account). **Test connection** is required: server reachable, accounts accepted, MySQL 8.0 or later, application account without schema rights, empty database. Existing server: "Connection encryption", "Require (default)", "Verify the certificate" or "Disabled (trusted network only)"; for "Verify the certificate", the authority is the file named by `SEUIL_DB_CA_FILE` (`.env` next to the compose file, not in the backup), otherwise the system certificates |
| 3 | Public address | The users' address, for example `https://reception.example.com` |
| 4 | First entity and administrator | Name and identifier of the entity, login and name of the administrator: a local rescue account with two-factor authentication, whose password is generated |
| 5 | E-mail (optional) | SMTP server, or "Skip" to set it later |
| 6 | Summary and installation | "Install": databases, schema, built-in roles, entity, administrator, in one to two minutes |
| 7 | Installation complete | Last page of the wizard. It first shows "They are shown only once: have something ready to write them down." and the "Show the administrator's details" button; the click displays the administrator's password, two-factor QR code and recovery codes, **only once**: do not reload this page. Opening the page without clicking neither shows nor uses up anything. A second submission of the same button within 30 seconds (double click, or a reload that resends the form) shows the same page again, as long as the wizard has not handed over to Arc Seuil; after that, from another tab or after the page is displayed anew, these details are no longer shown ("The administrator's details have already been shown, in another tab or earlier in this one."); the page then gives the recovery command and the button to the address; if the page was not displayed in full (connection cut), the codes are lost as well. Without the codes page being displayed, the wizard closes 15 minutes after the end of the installation and Arc Seuil opens; codes not shown are lost. If the wizard restarted before they were shown, they are lost as well and Arc Seuil opens without waiting for these 15 minutes. While the codes are waiting, the "Arc Seuil is starting…" page adds "The administrator's details have not been shown yet: open /install/done (if this page does not respond, create an emergency access with seuil:rescue_account)."; if the wizard is stopped, this link leads to a waiting page without a link that says: "The administrator's details are no longer available: create an emergency access with seuil:rescue_account (see the documentation)." Lost, or forgotten later: `docker compose -f compose.community.yaml exec web bin/rails "seuil:rescue_account[<identifiant>,<nom>]"`, full form in [docs/installation-assistant.md](docs/installation-assistant.md) (in French; the codes page gives it filled in). Then the address to open, exactly the one from screen 3 (any other is refused); "Open Arc Seuil" leads straight to it, ready in about a minute. After the click, the "Arc Seuil is starting…" page appears and reloads itself. |

The wizard **generates every secret itself** (encryption keys, session key, MySQL passwords) in the `seuil_config` and
`seuil_migration` volumes: none is asked for, none is displayed. Once the installation is finished, it **locks itself**:
`/install` no longer answers, and it always refuses to write into a database that already holds tables.

> **Back up the `seuil_config` and `seuil_migration` volumes together with the database.** The first holds the
> encryption keys: without them, the encrypted data (names, e-mails, signatures) cannot be read. The second holds the
> MySQL accounts. See [Backup and restore](#backup-and-restore).

The port (`8080`, on the loopback address by default), the variables written, the lock and recovery after an
interrupted installation are described in [docs/installation-assistant.md](docs/installation-assistant.md)
(in French).

### Going to production

After the wizard, the application still has to be exposed and connected to your information system:

- an **HTTPS reverse proxy** on the same host, in front of port `8080` (Nginx, Caddy…), with TLS 1.2 or later and a
  request size limit ([docs/installation.md](docs/installation.md#production-community));
- the **public address** given on screen 3: in production, always an `https://` address; `http://` only for a trial
  on a local network. Only this host name and those of `SEUIL_EXTRA_HOSTS` are served;
- the **connectors** (directory, access control, SMS, Wi-Fi…): add their variables to `/config/seuil.env` with
  `bin/seuil-config`, through the `config` service (`web` mounts this file read-only), then restart `web` and `jobs`:

  ```bash
  docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set KEY=value [KEY=value…]
  docker compose -f compose.community.yaml restart web jobs
  ```

  `set KEY=value` is for ordinary keys; only known keys are accepted. A **secret** (password, token, API key, or
  webhook or flow URL carrying its signature: `SMTP_PASSWORD`, `LDAP_BIND_PASSWORD`, `TEAMS_WORKFLOW_URL`,
  `SEUIL_INTRANET_WEBHOOK_URL`…) is ALWAYS given on standard input, never as an argument (`bin/seuil-config`
  refuses it). Typed by hand, without `-T`: the value is prompted for, with masked input:

  ```bash
  docker compose -f compose.community.yaml run --rm --no-deps config bin/seuil-config set LDAP_BIND_PASSWORD
  ```

  From a script, with `-T`, the value comes through a pipe or a file (a file leaves the secret in plain text on disk:
  delete it afterwards):

  ```bash
  docker compose -f compose.community.yaml run --rm --no-deps -T config bin/seuil-config set LDAP_BIND_PASSWORD < file
  ```

  An empty value is refused for a secret (to remove it: `unset`).

  Details: [docs/installation-assistant.md](docs/installation-assistant.md#variables). The names and settings of each
  connector are in [docs/installation.md](docs/installation.md). In production, no simulated connector (`fake`) is
  accepted: the application refuses to start and names the domain at fault.

A manual installation without the wizard (your own image, Kamal, `.env.production.example`) is still possible: see
[docs/installation.md](docs/installation.md#production-community).

### Evaluation and development

To try Arc Seuil with fictitious data (companies Acme SA and Globex SA), without the wizard:

```bash
git clone <repository-url> arc-seuil && cd arc-seuil
bin/setup
bin/dev
```

`bin/setup` prepares the images, local secrets (`.env`), dependencies, the MySQL database and the demonstration data;
`bin/dev` starts Arc Seuil on http://localhost:3400 (kiosk: `/kiosk`, back office: `/app`, API: `/api/docs`).

Demonstration accounts (fake directory `db/seeds/directory.yml`):

| Login | Entity | Role |
|---|---|---|
| b.keller | Acme SA | Administrator (and host) |
| a.martin | Acme SA | Reception (and host) |
| c.rossi | Acme SA | Security |
| d.favre | Acme SA | Host |
| f.dubois | Globex SA | Administrator |
| h.rochat | Globex SA | Reception (and host) |
| g.meier | Globex SA | Host |

Passwords: `acme-demo-password` for Acme SA, `globex-demo-password` for Globex SA. Outgoing e-mails are captured by
Mailpit at http://localhost:3425. These accounts exist only in development: in production, no fictitious data is
written and the fake directory is refused.

---

## First steps after installation

Sign in to `/app` with the rescue administrator account, then, in this order:

1. **Entity**: languages, privacy notice, settings of the links sent to visitors and of badges.
2. **Directory and roles**: connect the directory, map its groups to roles, run a synchronisation.
3. **Sites** (address, time zone, welcome texts, maps) and **visitor types** (form, journey).
4. **Policies** (written in the editor or imported from a PDF), **e-mail texts**, **data retention**.
5. **Tablet Studio**: home screen and journeys, then publish.
6. **Kiosks**: give the "Tablet name" and its site, "Register tablet", then "Generate a code" on its row; open
   `https://<your-host>/kiosk` on the iPad, type the code, add the page to the home screen and lock it with Guided
   Access. Try the journey preview before welcoming the first visitors.

The guide to each screen is in [docs/administration.md](docs/administration.md). The reception, host and security
guides are in [docs/utilisateur/](docs/utilisateur/) (in French).

---

## How it works

### Entities, sites and sharing

An **entity** is a company (or a tenant): it has its own users, visitors, policies, settings and audit log. A **site**
is a reception location with its time zone. A site can be **shared** by several entities, for example the lobby of a
building: each entity keeps its own data there, separate from the others. Reads across entities are limited to a shared
register (if each entity turns it on) and to the full site list while an evacuation is open.

### A visit from start to finish

1. The host **pre-registers** the visit (back office, Outlook or API). The server checks the watchlist in the
   background and sends the **calendar invitation**.
2. The visitor receives the appointment. Depending on the entity's settings, they can **sign the policy**, answer
   the questionnaire, opt in to the **SMS reminder** and add the **Wallet pass**.
3. On the day, they come to the **kiosk** (QR code or e-mail) and follow the **journey of their type**. The arrival
   is recorded, the host is notified (e-mail or Teams), and the badge, label and Wi-Fi are handed over.
4. They appear in the **register**, in the **"On site"** view and on the **evacuation list**.
5. They **leave** through the kiosk, or are checked out at the set time. Data are **purged** at the date set by the
   entity. Statistics keep aggregates without personal data.

### Roles and permissions

Every screen and every action relies on **fine-grained permissions**, grouped into four built-in roles:

- **Administrator**: everything, except reading the hosts' personal address books;
- **Receptionist**: visits, address book, badges, presence, evacuation;
- **Security**: viewing all visits, presence, evacuation and export of the emergency list, watchlist, their own
  actions in the audit log;
- **Host**: their own visits.

A custom role can never grant more than its creator or assigner holds. An entity always keeps at least one active
administrator. The server remains the only judge of rights: an address typed by hand in the browser shows
"This screen is not available to your role."

### Time and time zones

All times are entered and displayed in the **site's time zone**. End-of-day tasks (automatic check-out, no-shows) run
on site time. A screen that compares with "now" uses the server's time, never the workstation's.

### Background jobs

Scheduled jobs run in Solid Queue (`jobs` container), without Redis:

| Job | Frequency |
|---|---|
| Directory synchronisation | every hour |
| Visit reminders | every 15 minutes |
| Automatic check-outs, overstays, badge expiry | every 5 minutes |
| No-shows of the day | every 15 minutes |
| Recurring visits | every night (2 am) |
| Statistics, then retention purge | every night (3 am and 3:30 am) |
| Scheduled exports | every morning (6 am) |
| Parcel reminders | every hour |
| Invitations received by e-mail (Outlook) | every 5 minutes |
| Scheduled Studio publications | every minute |

---

## Architecture

```
            Tablet (Safari)          Browser (back office)        Visitor's phone            Third-party system
                   │                         │                             │                       │
                 /kiosk                     /app                        /visit/…                 /api/v1
                   └──────────────┬──────────┴─────────────────────────────┴───────────────────────┘
                                  │  HTTPS (your reverse proxy)
                        ┌─────────▼─────────┐        ┌──────────────────────────┐
                        │  web: Rails 8.1   │◄──────►│  jobs: Solid Queue       │
                        │  + Vue 3 (Vite)   │        │  (jobs, e-mails, sync)   │
                        └─────────┬─────────┘        └────────────┬─────────────┘
                                  │                               │
                        ┌─────────▼───────────────────────────────▼─────────┐
                        │ MySQL 8.4: data, queues, cache, real time         │
                        └───────────────────────────────────────────────────┘
                                  │ adapters (always in background jobs)
               Directory · SMTP/M365 · SMS · access control · Wi-Fi · Teams · Wallet
```

- **Four spaces**, each with its Vue application and access rules: `/kiosk` (device token), `/app` (directory,
  single sign-on or rescue account session, Pundit authorisation), `/api/v1` (Bearer token per entity, OpenAPI 3 at
  `/api/docs`) and `/visit/:token` (signed link).
- **Multi-entity**: every business table carries `tenant_id`. Isolation is enforced by the model
  (`acts_as_tenant`) and checked by a test suite that replays every route with the credentials of another entity.
- **Adapters**: each integration has an interface, a simulated connector for tests and real connectors. The
  external effects of an arrival (e-mail, badge, Wi-Fi, label) run in background jobs; the few calls made during a
  request (host search, sign-in) have a bounded timeout.
- **Append-only audit log**, hash-chained and anchored: MySQL triggers only accept appends, and checking the chain
  detects any change.
- **Real time** through Action Cable (Solid Cable), with no data in the signal: the client fetches the data again over
  HTTP.
- **Two MySQL accounts**: the application can only read and write rows. Migrations use a separate account.

Details in [docs/architecture.md](docs/architecture.md), decisions in [docs/adr/](docs/adr/) (in French).

---

## Operations

- **Containers**: `web` (application), `jobs` (background jobs), `mysql`. With the wizard, `config`, `installer` and
  `migrate` are added for preparation and migrations (roles detailed in
  [docs/installation-assistant.md](docs/installation-assistant.md)). Logs are JSON on standard output.
- **Probes**: `GET /up` (public, for the reverse proxy and the orchestrator) and `GET /up/jobs` (job queue health,
  protected by the `SEUIL_OPS_TOKEN` token).
- **Degraded mode**: no external service sits on the path of an arrival or of the emergency list. If the directory,
  e-mail, access control or Wi-Fi goes down, the reception keeps working: host search uses the local copy of the
  directory, and e-mails, badges and Wi-Fi access are retried in the background.
- **Scaling**: several `web` containers behind the proxy, on the same database.
- **Tablets**: monitored in "Kiosks". A silent tablet raises an alert.

Everything is described in [docs/exploitation.md](docs/exploitation.md) (in French).

---

## Updating

Back up first (see [Backup and restore](#backup-and-restore)), then (`git pull`, or `git checkout <version>` for a
specific version):

```bash
cd arc-seuil
git pull
docker compose -f compose.community.yaml up -d
```

`up -d` rebuilds the image from the updated code at every start, from the cache (example measured on a test machine: 5
images rebuilt in 21.4 s after a code change; longer if the dependencies or the Dockerfile change). The `migrate`
service applies the migrations with the migration account, and `web` and `jobs` only open the new version once the
schema is up to date. Each migration then synchronises the roles: permissions added by a new version join the built-in
roles. Nothing is ever removed, and custom roles stay as they are. Read [CHANGELOG.md](CHANGELOG.md) before updating:
behaviour changes are flagged there.

---

## Backup and restore

An Arc Seuil backup holds the MySQL database, the files (already encrypted on disk) and **the keys**: without them,
the encrypted data and the QR codes already issued are lost. The archive is **encrypted** with an *age* public key whose
private key stays off the server: the server writes backups it cannot read back. It is also **signed** with a server
key.

**Installation with the wizard**:

- **`bin/community-backup`** backs up the database, the files and the configuration of the `seuil_config` and
  `seuil_migration` volumes (keys and passwords included), to be run every day;
- **`bin/community-restore`** first checks the archive (`--check-only`), then restores onto a new server or after the
  volumes are lost. It never overwrites an existing installation. The age restore key must give no permission to
  the group or to others (`chmod 600`), otherwise it is refused.

Keys to create once, scheduling and full commands:
[docs/installation-assistant.md](docs/installation-assistant.md#sauvegarde-et-restauration) (in French).

**Manual installation** (`.env` file at the root):

- **`bin/backup`** makes the daily backup of the database, `storage/` and `.env`;
- **`bin/restore`** restores onto a new instance, after checking the signature;
- **`bin/restore-check`** runs a trial restore, to be done every quarter, proving the backups can be read back.

Keys, scheduling and step-by-step restore: [docs/exploitation.md](docs/exploitation.md#sauvegardes-disp-05).

---

## Security

- **Personal data encrypted** in the database (names, e-mails, phone numbers, signatures). Search uses derived
  tokens, never the plain text. No sequential identifiers in URLs.
- **Entity isolation** checked route by route by the test suite. Tamper-evident **audit log** (any change is detected)
  for every sensitive action: sign-ins, roles, exports, watchlist, purges, cross-entity reads.
- **Authentication**: directory, OIDC or SAML single sign-on, TOTP two-factor authentication. Rescue accounts are
  locked after 10 failures, and the other administrators are notified.
- **Rate limits** on sign-in, the kiosk, visitor links and the API. The refusal says how many minutes to wait in the
  back office and the visitor pages; the tablet asks to wait a few seconds.
- **QR codes and links**: encrypted tokens (AES-256-GCM), one key per purpose, with an expiry date.
- **Browser**: Content Security Policy without inline scripts, HSTS, secure cookies, allow-listed host names.
- **Production**: refuses to start with a missing, weak or sample secret, or with a simulated connector.
- **Tool chain**: Brakeman, bundler-audit and `npm audit` in continuous integration. Any advisory of moderate severity
  or higher blocks the build.

### Wizard security

- Leave `SEUIL_BIND_ADDRESS` at `127.0.0.1` (the default) unless needed: the wizard is not meant to be reachable from a
  public network. It runs from its start until the end of the installation, then 15 minutes at most, and no longer
  serves afterwards: started again by `up -d`, it exits at once, without showing a token.
- The wizard and the "Arc Seuil is starting…" page of its gate (503) refuse, through `Permissions-Policy`, the 17
  browser features they name (camera, microphone, location, payment…). The wizard does not set HSTS: TLS and HSTS are
  those of your reverse proxy.
- The installation token is shown in the log of the `installer` container: anyone who can read the server's Docker logs
  can obtain it (such access is already close to root).
- The token holder can have "Test connection" probe any TCP address reachable from the wizard (one message per class,
  never the server's answer): do not expose its port.
- 10 wrong tokens lock the token entry for 15 minutes, for everyone, even with the right token; an installation
  already started carries on.
- Until the administrator's codes have been shown (15 minutes at most), the "Arc Seuil is starting…" page shows any
  visitor that an installation has just finished.

Details: [docs/installation-assistant.md](docs/installation-assistant.md) (in French).

To report a vulnerability: [SECURITY.md](SECURITY.md). Please do not open a public issue.

---

## Development and tests

```bash
bin/dc bin/rails console
bin/dc bin/rspec
docker compose --profile ci run --rm ci
```

In order: the Rails console in the container; the Ruby tests (models, requests, system tests with Playwright); the full
continuous integration (`bin/ci`).

`bin/ci` is the single source of continuous integration:

- static analysis: RuboCop, ESLint, Prettier, vue-tsc;
- translations: parity of the three languages;
- security: Brakeman, dependency audits;
- tests: Vitest for the front end, RSpec for the server, Playwright system tests, including finger-driven journeys
  on an emulated iPad and WCAG 2.1 AA accessibility with axe-core;
- entity isolation, concurrency, reduced load;
- code coverage of at least 85%.

Working rules (migrations and `db/structure.sql`, adding a language, conventions):
[docs/developpement.md](docs/developpement.md) (in French).

---

## Contributing

Contributions are welcome: read [CONTRIBUTING.md](CONTRIBUTING.md) and the [code of conduct](CODE_OF_CONDUCT.md).
In short:

- one branch and one pull request per topic, with its tests;
- `bin/ci` green before submitting;
- code and identifiers in English, interface in French, German and English;
- examples with the fictitious companies Acme SA and Globex SA, never a real customer, a secret or an internal
  address.

---

## Documentation

| Document | Content |
|---|---|
| [docs/installation-assistant.md](docs/installation-assistant.md) | Installation wizard: screens, variables, lock, recovery, updating, backup |
| [docs/installation.md](docs/installation.md) | Configuration, connectors, manual installation, production, tablets |
| [docs/exploitation.md](docs/exploitation.md) | Backups, restore, monitoring, jobs, degraded mode |
| [docs/administration.md](docs/administration.md) | Administering an entity, screen by screen |
| [docs/utilisateur/](docs/utilisateur/) | Reception, host and security guides, paper fallback procedure |
| [docs/api.md](docs/api.md) | Public API: tokens, routes, errors, webhooks |
| [docs/migration-saas.md](docs/migration-saas.md) | Importing the address book and policies from another solution |
| [docs/architecture.md](docs/architecture.md) | Architecture and data model |
| [docs/adr/](docs/adr/) | Architecture decision records |
| [docs/securite/](docs/securite/) | Compliance with the security requirements, route matrix, penetration test |
| [docs/developpement.md](docs/developpement.md) | Development rules |
| [CHANGELOG.md](CHANGELOG.md) | Changes by version |

The detailed documentation is written in French; the interface is available in French, German and English.

---

## Licence

Arc Seuil Community is distributed under the **GNU Affero General Public License v3.0**: see [LICENSE](LICENSE). If
you modify Arc Seuil and offer it to others over a network, you must give them access to the source code of your
version. The image's third-party components and their licences: [NOTICE.md](NOTICE.md).

© Axionyx Sàrl and contributors.
