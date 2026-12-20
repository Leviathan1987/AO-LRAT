# AO-LRAT — AO Linux Risk Assessment Tool

`AO-LRAT.sh` esegue in automatico un **risk assessment di una macchina Linux**. Raccoglie dati da
più fonti (strumenti di terze parti e controlli di sistema), assegna a ogni problema un **impatto** e
una **probabilità** e calcola

> **RISCHIO = IMPATTO × PROBABILITÀ**   (scale 1–5, rischio 1–25)

Il risultato è una **tabella dei rischi ordinata**, mostrata a schermo e salvata in un **report a
semaforo** (HTML, con spiegazioni semplici), in un **report Word** e in **CSV**. L'assessment si lancia
**dentro la macchina** oppure **da fuori**: lo script entra da solo nel server via SSH, verifica di essere
integro (SHA-256), esegue l'analisi, riporta i risultati sul PC e ripulisce il server.

| Tabella dei rischi a schermo | Report a semaforo (HTML) |
|---|---|
| ![Tabella dei rischi nel terminale](docs/screenshot-terminale.png) | ![Report a semaforo](docs/screenshot-report.png) |

*Immagini e file in `esempi/` generati con i dati simulati dei test.*

---

## ⚡ Tutto con un solo comando

Copiare **una riga** nel terminale e premere Invio: scarica AO-LRAT nella home (o lo **aggiorna**, se
c'è già), entra nella cartella e avvia l'assessment. Funziona sia la prima volta sia le successive.
Serve solo `git` (sezione 2).

**Dentro la macchina da analizzare** (Linux) — alla prima domanda rispondere **1**, poi Invio a tutto:

```bash
cd ~ && (git -C AO-LRAT pull 2>/dev/null || git clone https://github.com/Leviathan1987/AO-LRAT.git) && cd AO-LRAT && bash AO-LRAT.sh
```

**Da fuori, da un PC Linux, macOS o WSL** — rispondere **2**, poi utente e indirizzo del server:

```bash
cd ~ && (git -C AO-LRAT pull 2>/dev/null || git clone https://github.com/Leviathan1987/AO-LRAT.git) && cd AO-LRAT && bash AO-LRAT.sh
```

**Da fuori, da un PC Windows** (PowerShell) — inserire utente e indirizzo del server:

```powershell
cd $HOME; if (Test-Path AO-LRAT) { git -C AO-LRAT pull } else { git clone https://github.com/Leviathan1987/AO-LRAT.git }; cd AO-LRAT; windows\AO-LRAT-remoto.bat
```

La stessa riga va bene anche le volte successive; in alternativa, dalla cartella `AO-LRAT`:
`bash AO-LRAT.sh` (Windows: `windows\AO-LRAT-remoto.bat`).
Per saltare le domande da fuori: `bash AO-LRAT.sh --remoto <utente>@<indirizzo-server>`.

---

## Indice

1. [Fonti integrate](#1-fonti-integrate)
2. [Requisiti](#2-requisiti)
3. [Installazione e avvio passo passo](#3-installazione-e-avvio-passo-passo)
4. [Modello di rischio](#4-modello-di-rischio)
5. [Output e recupero dei risultati](#5-output-e-recupero-dei-risultati)
6. [Considerazioni di sicurezza](#6-considerazioni-di-sicurezza)
7. [Provare il sistema](#7-provare-il-sistema)
8. [Limiti noti](#8-limiti-noti)
9. [Sviluppi futuri](#9-sviluppi-futuri)
10. [Riferimenti](#10-riferimenti)

Opzioni complete, file di configurazione, copia con `scp`, laboratorio, test e **problemi comuni** sono
nella **[guida di consultazione](docs/GUIDA.md)**.

---

## 1. Fonti integrate

| Fonte | Tipo | Cosa rileva |
|---|---|---|
| **Lynis** (CISOfy) | Tool di terze parti | Configurazione e hardening: SSH, autenticazione, firewall, kernel, permessi, servizi. Fornisce anche l'*hardening index* (0–100) |
| **OpenSCAP + definizioni OVAL** della distribuzione | Tool di terze parti + dati ufficiali del vendor | Vulnerabilità note (CVE / avvisi di sicurezza) non corrette nei pacchetti installati |
| **Gestore pacchetti** (apt, dnf, zypper, pacman, apk) | Sistema | Aggiornamenti in sospeso, distinguendo quelli di sicurezza dove possibile |
| **ss** (iproute2) | Sistema | Porte in ascolto, interfaccia e processo |
| **Nmap** | Tool di terze parti | Servizio e versione in ascolto su ogni porta (incrocia i dati di `ss`) |
| **Controllo firewall** | Sistema | Presenza di ufw, firewalld, nftables o iptables con policy di blocco |
| **chkrootkit** | Tool di terze parti | Rootkit e backdoor noti |
| **rkhunter** | Tool di terze parti | Rootkit, file sospetti, integrità dei binari di sistema |
| **ClamAV** | Tool di terze parti | Malware nei file |

Le fonti si confermano a vicenda: per esempio un servizio vulnerabile (OVAL) che risulta anche **esposto
in rete** (`ss`) riceve una probabilità più alta, e così una segnalazione di chkrootkit confermata da
rkhunter.

---

## 2. Requisiti

**Macchina da analizzare**

| Requisito | Dettagli |
|---|---|
| Sistema | Linux con `/etc/os-release` (tabella sotto); `bash` (su Alpine: `apk add bash`) |
| Privilegi | Utente **root** o con **sudo** (senza `sudo` lo script si rilancia da solo con `sudo`) |
| Rete | **Internet** per pacchetti, Lynis (GitHub), definizioni OVAL, firme ClamAV |
| Disco / RAM | ~**1,5 GB** liberi in `/var` alla prima esecuzione; **2 GB** di RAM consigliati per ClamAV (il controllo preliminare li verifica) |
| Servizi attivi | Solo per l'uso **da fuori**: server SSH (`openssh-server`, servizio `ssh`/`sshd`) |

Le **dipendenze vengono installate automaticamente**, solo se mancano: `chkrootkit`, `rkhunter`,
`clamav`, `openscap`, `nmap` e strumenti di base (`curl`, `iproute2`, `python3`…). **Lynis** viene
scaricato da GitHub in `/opt/ao-lrat` ed eseguito da lì. Nessuna libreria esterna: i report sono
generati con la sola libreria standard di Python.

| Famiglia | Distribuzioni | Gestore | OVAL usato | Note |
|---|---|---|---|---|
| Debian | Ubuntu, Debian, Mint, Kali… | `apt` | Canonical (Ubuntu), Debian Security (Debian) | Mint/Kali: vulnerabilità solo da aggiornamenti in sospeso |
| Red Hat | RHEL, CentOS, AlmaLinux, Rocky, Fedora | `dnf` / `yum` | Red Hat (RHEL/CentOS), AlmaLinux (Alma) | Attiva **EPEL** (e CRB) per chkrootkit, rkhunter, ClamAV. Rocky/Fedora: vulnerabilità da `dnf updateinfo` |
| SUSE | openSUSE Leap/Tumbleweed, SLES | `zypper` | SUSE (patch) | |
| Arch | Arch, Manjaro… | `pacman` | — | chkrootkit e OpenSCAP non sono nei repository ufficiali (solo AUR): saltati |
| Alpine | Alpine | `apk` | — | Supporto parziale |

**PC dell'operatore** (solo per l'uso da fuori)

| Sistema | Cosa serve |
|---|---|
| Linux / macOS / WSL | `git`, `bash` 4+, `ssh`, `scp`, `sha256sum` o `shasum` (di solito già presenti) |
| Windows 10/11 | **Git per Windows** (`winget install --id Git.Git -e`, poi riaprire il terminale) e **client OpenSSH** (già incluso; altrimenti Impostazioni → App → Funzionalità facoltative) |

**Dati da inserire**: utente e indirizzo del server, porta SSH se diversa da 22 (configurazione
guidata); a ogni esecuzione **password SSH** e **password sudo**. Nessuna password viene salvata.

---

## 3. Installazione e avvio passo passo

Nei comandi `<utente>`, `<indirizzo-server>` e `<nome>` sono segnaposto da sostituire.

### 3.1 Preparare la macchina da analizzare

1. Verificare sudo e internet: `sudo -v && ping -c1 github.com`
2. Annotare l'indirizzo IP: `ip -br a`
3. Solo per l'uso **da fuori**, attivare SSH:

   | Famiglia | Comandi |
   |---|---|
   | Debian / Ubuntu | `sudo apt install -y openssh-server && sudo systemctl enable --now ssh` |
   | RHEL / Rocky / Alma / Fedora | `sudo dnf install -y openssh-server && sudo systemctl enable --now sshd` |
   | openSUSE / SLES | `sudo zypper install -y openssh && sudo systemctl enable --now sshd` |
   | Arch | `sudo pacman -S --noconfirm openssh && sudo systemctl enable --now sshd` |

   Con un firewall attivo: `sudo ufw allow OpenSSH` (Ubuntu) oppure
   `sudo firewall-cmd --add-service=ssh --permanent && sudo firewall-cmd --reload`.
4. Su una VM: fare uno **snapshot** prima del primo assessment.

### 3.2 Dentro la macchina

```bash
git clone https://github.com/Leviathan1987/AO-LRAT.git
cd AO-LRAT
bash AO-LRAT.sh
```

Se manca `git`: `sudo apt install -y git` (o `dnf`, `zypper`, `pacman`). Alla prima domanda
rispondere **1**; lo script si rilancia con `sudo`, controlla rete, spazio e memoria, installa ciò che
manca ed esegue l'assessment. A fine analisi propone di **scaricare il report dal browser** del PC.

### 3.3 Da fuori (Linux, macOS, WSL o Windows)

| PC | Comandi |
|---|---|
| Linux / macOS / WSL | `git clone https://github.com/Leviathan1987/AO-LRAT.git` · `cd AO-LRAT` · `bash AO-LRAT.sh` → rispondere **2** |
| Windows (PowerShell) | `git clone https://github.com/Leviathan1987/AO-LRAT.git` · `cd AO-LRAT` · `windows\AO-LRAT-remoto.bat` |

Dopo utente, indirizzo e porta del server, lo script (o il lanciatore Windows):

1. apre **una sola connessione SSH** (password SSH chiesta una volta);
2. copia sé stesso in `/tmp` sul server e ne **confronta l'impronta SHA-256** con quella del PC;
3. solo se coincide lo esegue con `sudo` (password sudo);
4. riporta i risultati sul PC — `risultati/` (Linux) o `windows\risultati\` — e **cancella dal server**
   `/tmp/AO-LRAT.sh` e i file temporanei;
5. apre il **report a semaforo** nel browser.

Il lanciatore Windows usa **solo lo script del repository clonato**: non scarica codice da internet.
Su Windows la configurazione propone una **chiave SSH dedicata** (`%USERPROFILE%\.ssh\ao-lrat_ed25519`):
la password SSH si inserisce una sola volta, per installarla sul server, e poi non viene più chiesta
(resta quella di sudo). Lo script Linux usa invece un'unica connessione per tutto l'assessment, quindi
chiede la password SSH una sola volta per esecuzione.

### 3.4 Configurazione guidata

Il repository non contiene dati di nessun utente: alla prima esecuzione lo script fa alcune domande,
salva le risposte in `ao-lrat.conf` (permessi `600`, **escluso da git**) e parte. Ogni domanda ha un
valore predefinito: **Invio** lo accetta.

| Domanda | Invio = |
|---|---|
| Quale computer analizzare: **1** questo, **2** un altro via SSH | 1 |
| Utente, indirizzo e porta SSH del server (solo con 2) | obbligatori, porta 22 |
| Profilo: **1** rapido, **2** completo (tabella sotto) | rapido |
| Cartella dei risultati · nome della macchina nel report | predefinita · nome host |
| Report anonimo (senza nome host, IP e utente) | no |
| Saltare ClamAV | no (con poca memoria, nel profilo rapido: sì) |
| Rimuovere gli strumenti a fine assessment | no |
| Offrire il download del report dal browser (solo locale) | sì |
| Fare queste domande **a ogni avvio** | sì |

Prima della scelta del profilo viene mostrato il **controllo preliminare** (internet, spazio,
memoria) della macchina da analizzare: in locale direttamente, da fuori collegandosi al server via SSH
subito dopo utente, indirizzo e porta. Con poca memoria o poco spazio, nel profilo rapido la domanda
su ClamAV propone già di saltarlo; nel completo propone di includerlo. La scelta resta all'utente. Se il server non risponde entro 10 secondi, lo script elenca le verifiche da fare
(macchina accesa, indirizzo, SSH attivo, firewall, utente).
Con l'ultima domanda a **sì** le domande ricompaiono a ogni avvio già compilate; con **n** lo script
parte subito e le domande si rifanno con `--configura`.

| Profilo | Durata | Cosa controlla | Quando usarlo |
|---|---|---|---|
| **rapido** | 5–15 min | Nmap sulle 1000 porte più usate; ClamAV su `/home /root /tmp /var/tmp /dev/shm`, dove di solito finisce il malware | Prima valutazione, assessment ripetuti spesso, verifica dopo una correzione |
| **completo** | 20–45 min | Nmap su tutte le 65 535 porte; ClamAV anche su `/etc /opt /srv /usr/local` (con poca memoria è più lento) | Valutazione finale, server in produzione, sospetto di compromissione |

Lynis, OpenSCAP/OVAL, aggiornamenti, firewall, chkrootkit e rkhunter girano allo stesso modo in
entrambi i profili. Durata della prima esecuzione: 3–10 minuti in più per l'installazione.

### 3.5 Aggiornare, ripartire da zero, rimuovere

| Obiettivo | Comando |
|---|---|
| Versione installata | `bash AO-LRAT.sh --versione` |
| Aggiornare (le risposte restano) | `cd ~/AO-LRAT && git pull` |
| Ripartire da zero | `cd ~ && rm -rf ~/AO-LRAT && git clone https://github.com/Leviathan1987/AO-LRAT.git` (Windows: `Remove-Item -Recurse -Force $HOME\AO-LRAT`) |
| Cancellare i risultati | `rm -rf ~/AO-LRAT-<nome>-*` (sul PC: `risultati/` o `windows\risultati\`) |
| Rimuovere gli strumenti installati | `sudo bash AO-LRAT.sh --pulisci` (oppure ripristinare lo snapshot) |

`git clone` non sovrascrive una cartella esistente: se l'output non corrisponde a questo README,
ripartire da zero.

---

## 4. Modello di rischio

### Scale

| Valore | Impatto (danno se la minaccia si concretizza) | Probabilità (facilità con cui accade) |
|---|---|---|
| 1 | Trascurabile | Molto improbabile |
| 2 | Basso | Improbabile |
| 3 | Medio | Possibile |
| 4 | Alto | Probabile |
| 5 | Molto alto / compromissione del sistema | Quasi certo |

| Rischio (I × P) | Livello |
|---|---|
| 15 – 25 | **Critico** |
| 10 – 14 | **Alto** |
| 5 – 9 | **Medio** |
| 1 – 4 | **Basso** |

### Regole di assegnazione

| Fonte | Rilevazione | Impatto | Probabilità |
|---|---|---|---|
| ss + Nmap | Porta in ascolto su interfaccia non locale | Dal servizio: 5 per Telnet, FTP, TFTP, SMB, rsh/rlogin, VNC, Redis, MongoDB, Elasticsearch; 4 per database (MySQL, PostgreSQL), SNMP, NFS, RDP, rpcbind; 3 per SSH, HTTP, SMTP, DNS; 2 per HTTPS, CUPS; 3 altri TCP, 2 altri UDP | 4 se in ascolto su tutte le interfacce, 3 su un indirizzo specifico; **−1** se c'è un firewall attivo. Le porte solo su localhost non sono considerate esposte |
| Controllo firewall | Nessun firewall con policy di blocco (con servizi esposti) | 4 | 3 |
| Controllo SSH (systemd / pacchetti) | Server SSH attivato o installato da 7 giorni o meno (possibile attivazione solo per l'assessment) | 3 | 2 |
| OpenSCAP / OVAL | Avviso di sicurezza non corretto | Dalla gravità del vendor: Critical 5, High/Important 4, Medium/Moderate 3, Low 2, Negligible 1 (3 se non indicata) | 3; **4** se riguarda un servizio esposto in rete |
| Gestore pacchetti | Aggiornamenti di sicurezza in sospeso | 4 | 3; **4** se confermati da OVAL |
| Gestore pacchetti | Altri aggiornamenti in sospeso | 2 (3 se la sicurezza non è distinguibile) | 2 (3 se la sicurezza non è distinguibile) |
| Lynis | Warning | Dalla categoria del test (vedi sotto), minimo 3 | 4 |
| Lynis | Suggerimento | Dalla categoria del test | 2 |
| chkrootkit | `INFECTED` | 5 | 2 (falsi positivi frequenti); **4** se confermato da rkhunter |
| rkhunter | Warning su login root via SSH | 4 | 3 |
| rkhunter | Warning su rootkit, file nascosti o sospetti | 5 | 2 |
| rkhunter | Altri warning | 3 | 2 |
| ClamAV | File infetto | 5 | 4 |

Impatto delle categorie Lynis: AUTH, SSH, FIRE, INSE (servizi insicuri), DBS **4** —
NETW, PKGS, KRNL, FILE, BOOT, MALW, HTTP, PHP, CRYP, CONT, FINT, LDAP, NFS, SNMP **3** —
ACCT, LOGG, TIME, HRDN, TOOL, USB, STRG, NAME, SCHD, PROC, SHLL, MAIL, SQD, RBAC **2** —
BANN, DEB **1** — altre **2**.

Le regole sono nel codice (sezione Python di `AO-LRAT.sh`, dizionari `SERV_IMPATTO`, `SEV`, `CAT_IMPATTO`)
e possono essere adattate al contesto (per esempio alzando l'impatto su un server che tratta dati
personali).

---

## 5. Output e recupero dei risultati

Cartella `AO-LRAT-<nome>-<data>/` (permessi **700**) nella home dell'utente, oppure sul PC con l'uso
da fuori:

| File | Contenuto |
|---|---|
| `report.html` | **Report a semaforo**: giudizio complessivo (rosso / giallo / verde), conteggio per livello, i 5 rischi più importanti spiegati (*cosa significa, perché è pericoloso, come risolvere*), tabella completa filtrabile per livello e con ricerca, fonti e limiti. Si apre con qualsiasi browser, anche senza internet |
| `report-<nome>-<data>.docx` | **Report Word**: dati della macchina, riepilogo, metodo, tabella dei rischi colorata per livello con contromisure, stato delle fonti, limiti |
| `rischi.csv` | Tabella dei rischi (separatore `;`, apribile con Excel) |
| `oval-report.html` | Dettaglio completo delle vulnerabilità OVAL (se disponibile) |
| `output-grezzi/` | Output originali di ogni fonte (Lynis, OVAL, ss, Nmap, firewall, SSH, chkrootkit, rkhunter, ClamAV, aggiornamenti) |

Per portare i risultati sul PC: **da fuori** arrivano da soli; **dentro la macchina** basta rispondere
Invio a *"Vuoi scaricare il report dal browser?"* e aprire sul PC il link mostrato (valido 15 minuti,
con codice casuale). In alternativa `scp` o la cartella condivisa di VirtualBox
([guida, sezione 3](docs/GUIDA.md#3-consultare-e-copiare-i-risultati)). Log completo:
`/var/log/ao-lrat.log`.

---

## 6. Considerazioni di sicurezza

Uno strumento di risk assessment va valutato anch'esso come fonte di rischio. Cosa comporta AO-LRAT
e come lo mitiga:

| Aspetto | Rischio | Mitigazione in AO-LRAT | Cosa fare |
|---|---|---|---|
| **Server SSH** richiesto dall'uso da fuori | Se attivato solo per l'assessment, aggiunge un servizio esposto | Lo script rileva un SSH attivato da 7 giorni o meno, lo segnala nel report e ricorda come disattivarlo | A fine lavoro: `sudo systemctl disable --now ssh` (RHEL/SUSE/Arch: `sshd`) |
| **Esecuzione con root** di un file copiato via rete | Un file alterato verrebbe eseguito come root sul server | Impronta **SHA-256** calcolata sul PC e verificata sul server **prima** dell'esecuzione; se non coincide l'esecuzione è annullata e il file cancellato | Usare lo script del repository clonato (il lanciatore Windows non scarica codice da internet) |
| **Chiave SSH** (lanciatore Windows, facoltativa) | Accesso permanente dal PC al server senza password | Chiave dedicata `ao-lrat_ed25519` con commento `ao-lrat`, creata solo se si risponde sì; la chiave privata resta nel profilo dell'utente Windows | Per revocarla, sul server: `sed -i '/ ao-lrat$/d' ~/.ssh/authorized_keys`; sul PC cancellare `%USERPROFILE%\.ssh\ao-lrat_ed25519*` |
| File temporanei sul server | Tracce dello strumento in `/tmp` e nella home | `/tmp/AO-LRAT.sh` e `~/AO-LRAT-ultimo` vengono **cancellati** a fine esecuzione | — |
| **Report** con l'elenco delle debolezze | Chi li legge sa dove attaccare | Cartelle dei risultati con permessi **700**, log e configurazione **600**, opzione `--anonimo` | Non pubblicare i report (né nel repository: `risultati/` è in `.gitignore`) |
| Download del report dal browser | Porta aperta temporaneamente | Solo indirizzo di rete locale, solo la cartella dei risultati, link con codice casuale, chiusura dopo l'uso o 15 minuti, regola firewall rimossa | Usarlo solo su reti fidate; `--no-condividi` per disattivarlo |
| **Strumenti installati** | Pacchetti in più e servizio di aggiornamento ClamAV (`clamav-freshclam`) sulla macchina analizzata | Elenco dei pacchetti aggiunti salvato; `--pulisci` li rimuove; Lynis eseguito da `/opt/ao-lrat` senza installazione; nessun pandoc o libreria esterna | Snapshot prima dell'assessment oppure `--pulisci` |
| Configurazione | Indirizzo e utente del server su disco | `ao-lrat.conf` con permessi 600, escluso da git, nessuna password salvata | — |

---

## 7. Provare il sistema

Ambiente usato per lo sviluppo: **VirtualBox 7.2**, VM **Ubuntu Server 26.04 LTS** (1–2 vCPU, 2 GB RAM,
25 GB disco) con scheda **NAT** (internet) e scheda **solo host** (SSH dal PC, rete `192.168.56.x`),
`openssh-server` attivo, utente con sudo. Prima di ogni prova ripristinare lo **snapshot**.

1. **Dentro**: sezione 3.2 → verificare tabella a schermo, `report.html`, download dal browser.
2. **Da fuori**: sezione 3.3 da Windows o Linux → verificare `[OK] Integrita verificata`, risultati sul
   PC, server ripulito (`ls /tmp/AO-LRAT.sh` sul server: file inesistente).
3. **Risultati**: in `rischi.csv` ogni riga ha *Rischio = Impatto × Probabilità*; la colonna *Fonti*
   mostra più strumenti.

Per vedere **tutte le categorie** di rischio (FTP esposto, SSH insicuro, firewall spento, file di test
EICAR…) e confrontare prima/dopo la correzione: [guida, sezione 4](docs/GUIDA.md#4-laboratorio-vedere-tutte-le-categorie-di-rischio).
I **test automatici** (`bash test/esegui-test.sh`, senza root) simulano 8 distribuzioni, la modalità
remota e il blocco di uno script alterato: [guida, sezione 5](docs/GUIDA.md#5-test-automatici-ed-esempi).

---

## 8. Limiti noti

- Impatto e probabilità sono **stime basate su regole fisse**: vanno validate da un analista in base al
  ruolo della macchina e ai dati trattati.
- Nmap è eseguito **dall'interno** (localhost): la vista di un attaccante esterno richiede una scansione
  da un'altra macchina (`nmap -sV -p- <ip>` da Kali o dal PC).
- Il profilo **rapido** limita Nmap alle 1000 porte principali e ClamAV alle cartelle più a rischio: per
  la valutazione completa usare `--completo`.
- OVAL controlla solo i pacchetti del gestore della distribuzione: software installato a mano, Snap,
  Flatpak e container non sono coperti. Su distribuzioni senza OVAL ufficiale (Rocky, Fedora, Mint,
  Arch…) le vulnerabilità sono stimate dagli aggiornamenti in sospeso.
- rkhunter non ha nuove versioni dal 2018: non riconosce i rootkit più recenti.
- Gli strumenti installati **modificano la macchina analizzata**: usare uno snapshot o `--pulisci`.
- Su Arch `pacman -Sy` aggiorna gli indici senza aggiornare il sistema (aggiornamento parziale).
- La versione 2.8 è stata verificata con i test automatici ([guida, sezione 5](docs/GUIDA.md#5-test-automatici-ed-esempi)) per Ubuntu, Debian, Rocky,
  AlmaLinux, Fedora, openSUSE, Arch e Mint; l'uso su macchine reali va confermato per ogni famiglia.
  Il lanciatore Windows non è coperto dai test automatici.

---

## 9. Sviluppi futuri

- **Punteggio di conformità XCCDF** di OpenSCAP (profilo CIS Level 1 / ANSSI / STIG) come percentuale nel riepilogo.
- **Probabilità basata su dati reali**: punteggio **EPSS** (probabilità di sfruttamento) e catalogo
  **CISA KEV** (vulnerabilità sfruttate attivamente) per le CVE trovate da OVAL; impatto da **CVSS** (NVD).
- **Scansione Nmap dall'esterno** in modalità remota, dal PC dell'operatore verso il server.
- **Confronto tra due assessment** (prima/dopo l'hardening) con evidenza dei rischi risolti e nuovi.
- **Correzione guidata** (`--correggi`) dei problemi più comuni, con conferma e possibilità di annullare.
- **Chiavi SSH** create e installate automaticamente alla prima connessione remota.
- **Scansioni in parallelo** sulle macchine con più CPU.
- **Esecuzione programmata** (timer systemd) con report periodici.
- **Profilo di contesto** (es. `--contesto web|database|workstation`) per pesare diversamente gli impatti.
- **Più macchine in parallelo** (elenco di host o inventario Ansible) con report riepilogativo.
- Export **JSON** per integrazione con SIEM/dashboard.
- OVAL per altre distribuzioni (Rocky Linux, Oracle Linux) e supporto completo ad Alpine e Gentoo.

---

## 10. Riferimenti

**Strumenti**
- Lynis – <https://cisofy.com/lynis/> · pacchetti: <https://packages.cisofy.com/community/#debian-ubuntu> · sorgenti: <https://github.com/CISOfy/lynis>
- chkrootkit – <https://www.chkrootkit.org/>
- rkhunter – <https://en.wikipedia.org/wiki/Rkhunter> · <https://rkhunter.sourceforge.net/>
- ClamAV – <https://www.clamav.net/>
- Nmap – <https://nmap.org/>
- OpenSCAP – <https://www.open-scap.org/>
- Installazione di OpenSCAP su Ubuntu 26.04 – <https://www.server-world.info/en/note?os=Ubuntu_26.04&p=openscap>
- Guida dettagliata OpenSCAP su Ubuntu – <https://oneuptime.com/blog/post/2026-01-15-run-openscap-compliance-scans-ubuntu/view>

**OVAL**
- OVAL (MITRE) – <https://oval.mitre.org/> · OVAL Community – <https://github.com/OVAL-Community/OVAL>
- Canonical (Ubuntu) – <https://security-metadata.canonical.com/oval/>
- Debian – <https://www.debian.org/security/oval/>
- Red Hat – <https://access.redhat.com/security/data/oval/v2/>
- AlmaLinux – <https://wiki.almalinux.org/documentation/oval-streams.html>
- SUSE – <https://security-data.suse.com/oval/>

**Sicurezza dello strumento**
- OpenSSH, verifica delle chiavi host – <https://man.openbsd.org/ssh#VERIFYING_HOST_KEYS>
- `sha256sum` (GNU coreutils) – <https://www.gnu.org/software/coreutils/manual/html_node/sha2-utilities.html>

**Gestione dei pacchetti**
- Snap vs APT – <https://mikerodionov.medium.com/snap-vs-apt-e2bd51412c8c>
- EPEL – <https://docs.fedoraproject.org/en-US/epel/>

**Metodologia del rischio**
- NIST SP 800-30 Rev. 1, *Guide for Conducting Risk Assessments* – <https://csrc.nist.gov/pubs/sp/800/30/r1/final>
- ISO/IEC 27005, *Information security risk management* – <https://www.iso.org/standard/80585.html>
- OWASP Risk Rating Methodology – <https://owasp.org/www-community/OWASP_Risk_Rating_Methodology>
- CIS Benchmarks – <https://www.cisecurity.org/cis-benchmarks>
- FIRST EPSS – <https://www.first.org/epss/> · CISA KEV – <https://www.cisa.gov/known-exploited-vulnerabilities-catalog>

---

*Da usare solo su sistemi propri o con autorizzazione esplicita del proprietario.*
