# AO-LRAT — AO Linux Risk Assessment Tool

`AO-LRAT.sh` è uno script Bash che esegue in automatico un **risk assessment di una macchina Linux**.
Raccoglie dati da più fonti (strumenti di terze parti e controlli di sistema), assegna a ogni
problema rilevato un **impatto** e una **probabilità** e calcola

> **RISCHIO = IMPATTO × PROBABILITÀ**   (scale 1–5, rischio 1–25)

Il risultato è una **tabella dei rischi ordinata**, mostrata a schermo e salvata in un **report Word
(.docx)**, in **CSV** (apribile con Excel) e in **Markdown**.

L'assessment si può lanciare **direttamente dentro la macchina** oppure **da fuori**: lo script entra
da solo nel server via SSH, esegue l'analisi e riporta i risultati sul PC dell'operatore.

---

## Indice

1. [Fonti integrate](#1-fonti-integrate)
2. [Requisiti](#2-requisiti)
3. [Installazione e avvio (passo passo)](#3-installazione-e-avvio-passo-passo)
4. [Opzioni](#4-opzioni)
5. [Provare il sistema nella sua interezza](#5-provare-il-sistema-nella-sua-interezza)
6. [Modello di rischio](#6-modello-di-rischio)
7. [Output](#7-output)
8. [Consultare e recuperare i risultati](#8-consultare-e-recuperare-i-risultati)
9. [Struttura del repository e funzionamento](#9-struttura-del-repository-e-funzionamento)
10. [Problemi comuni](#10-problemi-comuni)
11. [Limiti noti](#11-limiti-noti)
12. [Sviluppi futuri](#12-sviluppi-futuri)
13. [Riferimenti](#13-riferimenti)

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

### Macchina da analizzare

| Requisito | Dettagli |
|---|---|
| Sistema operativo | Linux con `/etc/os-release` (vedi tabella sotto) |
| Shell | `bash` (su Alpine va installata prima: `apk add bash`) |
| Privilegi | Utente **root** o utente con **sudo** |
| Rete | Accesso a **internet** (repository dei pacchetti, GitHub per Lynis, server OVAL del vendor, firme ClamAV). Servono DNS funzionante e, se presente, proxy configurato per il gestore pacchetti |
| Spazio su disco | Circa **1 GB** libero (database ClamAV ~300 MB, definizioni OVAL fino a qualche centinaio di MB, pacchetti) |
| RAM | **2 GB** consigliati (ClamAV carica le firme in memoria); con meno usare `--no-clamav` |
| Servizi attivi | Solo per l'uso **da fuori**: server SSH attivo (`openssh-server`, servizio `ssh`/`sshd`) |

Le **dipendenze vengono installate automaticamente** dallo script con il gestore pacchetti della
distribuzione:

| Famiglia | Distribuzioni | Gestore | OVAL usato | Note |
|---|---|---|---|---|
| Debian | Ubuntu, Debian, Mint, Kali… | `apt` | Canonical (Ubuntu), Debian Security (Debian) | Mint/Kali: vulnerabilità solo da aggiornamenti in sospeso |
| Red Hat | RHEL, CentOS, AlmaLinux, Rocky, Fedora | `dnf` / `yum` | Red Hat (RHEL/CentOS), AlmaLinux (Alma) | Attiva **EPEL** (e CRB) per chkrootkit, rkhunter, ClamAV. Rocky/Fedora: vulnerabilità da `dnf updateinfo` |
| SUSE | openSUSE Leap/Tumbleweed, SLES | `zypper` | SUSE (patch) | |
| Arch | Arch, Manjaro… | `pacman` | — | chkrootkit e OpenSCAP non sono nei repository ufficiali (solo AUR): saltati |
| Alpine | Alpine | `apk` | — | Supporto parziale |

Pacchetti installati: `chkrootkit`, `rkhunter`, `clamav` (+ `freshclam`), `openscap-scanner`/`openscap-utils`,
`nmap` e strumenti di base (`curl`, `tar`, `gzip`, `bzip2`, `iproute2`, `python3`).
**Lynis** non viene installato: l'ultima versione viene scaricata da GitHub in `/opt/ao-lrat/lynis` ed
eseguita da lì.

### PC dell'operatore (solo per l'uso da fuori)

| Sistema | Cosa serve |
|---|---|
| Linux / macOS / WSL | `git`, `bash`, `ssh`, `scp` (di solito già presenti) |
| Windows | **Git per Windows** (per `git clone`), **client OpenSSH** (già incluso in Windows 10/11; altrimenti Impostazioni → App → Funzionalità facoltative → *Client OpenSSH*) e il lanciatore `windows/AO-LRAT-remoto.bat` del repository |

Dati da inserire: **utente e indirizzo del server** (`utente@indirizzo`), porta SSH se diversa da 22,
**password SSH** (o chiave) e **password sudo** dell'utente remoto.

---

## 3. Installazione e avvio (passo passo)

Tempo indicativo della prima esecuzione: **5–15 minuti** con `--no-clamav`, **20–45 minuti** con la
scansione ClamAV completa (dipende dalla velocità della macchina e della connessione).

### 3.1 Preparare la macchina da analizzare

1. Verificare di avere un utente con **sudo** e l'accesso a **internet**:
   ```bash
   sudo -v && ping -c1 github.com
   ```
2. Annotare l'**indirizzo IP** della macchina (serve solo per l'uso da fuori):
   ```bash
   ip -br a
   ```
3. Solo per l'**uso da fuori**: installare e avviare il server SSH.

   | Famiglia | Comandi |
   |---|---|
   | Debian / Ubuntu | `sudo apt install -y openssh-server && sudo systemctl enable --now ssh` |
   | RHEL / Rocky / Alma / Fedora | `sudo dnf install -y openssh-server && sudo systemctl enable --now sshd` |
   | openSUSE / SLES | `sudo zypper install -y openssh && sudo systemctl enable --now sshd` |
   | Arch | `sudo pacman -S --noconfirm openssh && sudo systemctl enable --now sshd` |

   Se è attivo un firewall, aprire SSH: `sudo ufw allow OpenSSH` (Ubuntu) oppure
   `sudo firewall-cmd --add-service=ssh --permanent && sudo firewall-cmd --reload` (RHEL/SUSE).

4. Consigliato su una VM: fare uno **snapshot** prima del primo assessment (vedi sezione 5).

### 3.2 Configurazione personale: si fa una volta sola

Nel repository non ci sono dati di nessun utente. **Alla prima esecuzione** lo script (o il
lanciatore Windows) fa alcune domande, salva le risposte in `ao-lrat.conf` accanto allo script e
avvia subito l'assessment. **Dalle volte successive basta lanciarlo, senza domande**: lo script
sceglie da solo se lavorare su questa macchina (rilanciandosi con `sudo` se serve) o collegarsi al
server remoto.

| Domanda | Chiave salvata | Default (Invio) |
|---|---|---|
| Quale computer analizzare: **1** = quello su cui si sta scrivendo (si sceglie dentro il server/VM), **2** = un altro computer raggiunto via SSH (si sceglie dal proprio PC) | `MODALITA` | 1 (`locale`) |
| Utente SSH sul server, con sudo (solo remoto) | `SERVER_UTENTE` | — obbligatorio |
| Indirizzo IP o nome del server (solo remoto) | `SERVER_INDIRIZZO` | — obbligatorio |
| Porta SSH (solo remoto) | `SERVER_PORTA` | 22 |
| Cartella sul PC per i risultati (solo remoto) | `CARTELLA_RISULTATI_PC` | `./risultati` (Windows: `windows\risultati`) |
| Cartella per i risultati (solo locale) | `CARTELLA_OUTPUT_SERVER` | Home dell'utente |
| Nome della macchina nel report | `ETICHETTA` | Nome host (`macchina` se anonimo) |
| Report anonimo, senza nome host, IP e utente | `ANONIMO` | no |
| Saltare ClamAV | `NO_CLAMAV` | no |
| Rimuovere gli strumenti a fine assessment | `PULISCI` | no |

- Per cambiare le risposte: `bash AO-LRAT.sh --configura` (Windows: `windows\AO-LRAT-remoto.bat --configura`).
- In alternativa il file si può compilare a mano partendo dal modello commentato:
  `cp ao-lrat.conf.example ao-lrat.conf` (Windows: `copy …`) e poi modificarlo.
- `ao-lrat.conf` è **escluso da git** e viene creato con permessi `600` (leggibile solo dall'utente):
  i dati personali non finiscono nel repository.
- Le opzioni da riga di comando (sezione 4) prevalgono sempre sul file; `--non-interattivo`
  disattiva le domande (utile per automazioni).
- Nei comandi di questo README `<utente>`, `<indirizzo-server>` e `<nome>` sono segnaposto da
  sostituire con i propri valori.

### 3.3 Metodo A – dentro la macchina

```bash
git clone https://github.com/Leviathan1987/AO-LRAT.git
cd AO-LRAT
sudo bash AO-LRAT.sh
```

Alla prima esecuzione rispondere **1** (questa macchina) alle domande del punto 3.2; le volte
successive basta rilanciare lo stesso comando. Funziona anche senza `sudo` (`bash AO-LRAT.sh`):
lo script si rilancia da solo con `sudo` e chiede la password.

Se `git` non è installato: `sudo apt install -y git` (Debian/Ubuntu), `sudo dnf install -y git`
(RHEL/Fedora), `sudo zypper install -y git` (SUSE), `sudo pacman -S git` (Arch).

In alternativa, senza git, basta scaricare il solo script:

```bash
wget -O AO-LRAT.sh https://raw.githubusercontent.com/Leviathan1987/AO-LRAT/main/AO-LRAT.sh
sudo bash AO-LRAT.sh
```

### 3.4 Metodo B – da fuori, con Linux, macOS o WSL

Sul **PC dell'operatore** (non sul server):

```bash
git clone https://github.com/Leviathan1987/AO-LRAT.git
cd AO-LRAT
bash AO-LRAT.sh
```

Alla prima esecuzione rispondere **2** (server remoto) e inserire utente, indirizzo e porta del
server (punto 3.2); le volte successive basta `bash AO-LRAT.sh`. In alternativa, senza
configurazione: `bash AO-LRAT.sh --remoto <utente>@<indirizzo-server>`. Lo script si
connette una volta sola (la password SSH viene chiesta una volta), copia sé stesso in `/tmp` sul
server, lo esegue con `sudo` (viene chiesta la password sudo) e scarica i risultati in
`CARTELLA_RISULTATI_PC` (default `./risultati/`).

### 3.5 Metodo C – da fuori, con Windows

Requisiti sul PC: **Git per Windows** (`winget install --id Git.Git -e`, oppure da
<https://git-scm.com/download/win>) e il **client OpenSSH**, già presente in Windows 10/11.

In PowerShell o nel Prompt dei comandi:

```
git clone https://github.com/Leviathan1987/AO-LRAT.git
cd AO-LRAT
windows\AO-LRAT-remoto.bat
```

Alla prima esecuzione il lanciatore chiede utente, indirizzo e porta del server e le opzioni
(punto 3.2), poi parte; le volte successive basta rilanciarlo (anche con doppio clic). In
alternativa, senza configurazione:
`windows\AO-LRAT-remoto.bat <utente>@<indirizzo-server> -p 2222 --no-clamav --anonimo`.
I risultati finiscono in `CARTELLA_RISULTATI_PC` (default `windows\risultati\`) e il report Word si apre da solo.

### 3.6 Cosa aspettarsi

Al termine compaiono a schermo il riepilogo (numero di rischi per livello e hardening index di
Lynis) e la tabella dei rischi principali, seguiti dal percorso della cartella dei risultati
(sezione 7). Le cartelle `risultati/` create dentro il repository sono escluse da git
(`.gitignore`).

---

## 4. Opzioni

| Opzione | Effetto |
|---|---|
| *(nessuna)* | Prima volta: configurazione guidata. Poi: installa ciò che manca, esegue tutte le fonti, calcola i rischi e crea il report (in locale o sul server, secondo `ao-lrat.conf`) |
| `--no-clamav` | Salta ClamAV (la scansione più lenta, 10–30 minuti) |
| `--solo-installazione` | Installa gli strumenti e si ferma |
| `--reinstalla` | Ripete l'installazione anche se gli strumenti ci sono già |
| `--pulisci` | A fine assessment **rimuove i pacchetti installati dallo script** e `/opt/ao-lrat`, riportando la macchina allo stato iniziale |
| `--output /cartella` | Salva i risultati in un'altra cartella (es. `/media/sf_condivisa` di VirtualBox) |
| `--remoto <utente>@<server>` | Esegue l'assessment su un'altra macchina via SSH; senza argomento usa `SERVER_UTENTE` e `SERVER_INDIRIZZO` di `ao-lrat.conf` |
| `--configura` | Rifà la configurazione guidata e aggiorna `ao-lrat.conf` |
| `--locale` | Forza l'assessment su questa macchina anche se `ao-lrat.conf` indica `remoto` |
| `--config FILE` | Usa un file di configurazione diverso da `ao-lrat.conf` |
| `--non-interattivo` | Nessuna domanda e nessun file di configurazione letto (usato dallo script stesso sul server remoto) |
| `--etichetta NOME` | Usa `NOME` al posto del nome host nelle cartelle, nei file e nel report |
| `--anonimo` | Il report non contiene nome host, indirizzi IP e utente |
| `-p`, `--porta N` | Porta SSH per `--remoto` (default 22) |
| `--help` | Istruzioni |

---

## 5. Provare il sistema nella sua interezza

Ambiente consigliato (quello usato per lo sviluppo):

| Elemento | Configurazione |
|---|---|
| Hypervisor | VirtualBox 7.2 |
| Macchina da analizzare | Ubuntu Server 26.04 LTS, 1–2 vCPU, 2 GB RAM, 25 GB disco |
| Rete della VM | Scheda 1 **NAT** (internet per i pacchetti) + Scheda 2 **solo host** (accesso SSH dal PC, indirizzo della rete `192.168.56.x`) |
| Servizi | `openssh-server` attivo (solo per l'uso da fuori) |
| Utente | Utente con sudo creato durante l'installazione |

**Snapshot**: fare uno snapshot della VM prima del primo assessment. Gli strumenti installati
modificano la macchina analizzata e lo snapshot permette di tornare allo stato originale
(in alternativa usare `--pulisci`).

Per vedere **tutte le categorie** di rischio nel report si possono creare, solo su una VM di prova,
alcune situazioni volutamente insicure e poi confrontare i risultati prima e dopo la correzione:

| Per vedere… | Azione di prova (VM di laboratorio) | Correzione da verificare |
|---|---|---|
| Rischio di rete critico | `sudo apt install vsftpd` (FTP in ascolto su tutte le interfacce) | `sudo apt purge vsftpd` |
| Configurazione SSH insicura | In `/etc/ssh/sshd_config` impostare `PermitRootLogin yes`, poi `sudo systemctl restart ssh` | Riportare `PermitRootLogin no` |
| Firewall assente | Lasciare `ufw` disattivato | `sudo ufw allow OpenSSH && sudo ufw enable` |
| Vulnerabilità OVAL | Fare l'assessment prima di aggiornare il sistema | `sudo apt update && sudo apt full-upgrade` |
| Malware (ClamAV) | Scaricare il **file di test EICAR** (innocuo, riconosciuto da tutti gli antivirus) dal sito ufficiale [eicar.org](https://www.eicar.org/download-anti-malware-testfile/) in `/tmp` | Cancellare il file |

Ripetendo l'assessment dopo le correzioni, le righe corrispondenti spariscono dalla tabella e
l'hardening index di Lynis sale.

---

## 6. Modello di rischio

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

## 7. Output

Cartella `AO-LRAT-<nome>-<data>/` (nella home dell'utente che ha usato sudo, o in `--output`):

| File | Contenuto |
|---|---|
| `report-<nome>-<data>.docx` | **Report Word**: dati della macchina, riepilogo, metodo, tabella dei rischi colorata per livello con contromisure, stato delle fonti, limiti |
| `rischi.csv` | Tabella dei rischi (separatore `;`, apribile con Excel) |
| `report.md` | Stesso report in Markdown |
| `oval-report.html` | Dettaglio completo delle vulnerabilità OVAL (se disponibile) |
| `output-grezzi/` | Output originali di ogni fonte (Lynis, OVAL, ss, Nmap, chkrootkit, rkhunter, ClamAV, aggiornamenti, firewall) |

Durante l'esecuzione l'output di ogni strumento è mostrato a schermo; alla fine compare la tabella
dei rischi principali. Il log completo è in `/var/log/ao-lrat.log`.

---

## 8. Consultare e recuperare i risultati

### Consultare i risultati sul server

Il server di solito non ha interfaccia grafica: il report Word e l'HTML di OVAL si aprono sul PC,
mentre tabella e testi si leggono anche dal terminale.

```bash
cd ~/AO-LRAT-<nome>-<data>
```

| Cosa vedere | Comando |
|---|---|
| Tabella dei rischi in colonne | `column -s';' -t < rischi.csv \| less -S` |
| Solo rischi critici e alti | `grep -E ';(Critico\|Alto);' rischi.csv` |
| Report completo in testo | `less report.md` |
| Output originali di uno strumento | `ls output-grezzi/` e poi `less output-grezzi/<file>` |

In `less`: frecce per scorrere (anche in orizzontale con `-S`), `/testo` per cercare, `q` per uscire.

### Portare i risultati sul PC

| Metodo | Come | Quando usarlo |
|---|---|---|
| **Automatico** | Lanciare l'assessment da fuori: `bash AO-LRAT.sh --remoto utente@host` (Linux/macOS) o `windows\AO-LRAT-remoto.bat utente@host` (Windows) | Sempre, se il server ha SSH: i risultati arrivano sul PC da soli |
| **scp** dal PC | Vedi sotto | Assessment già eseguito dentro la macchina |
| **Cartella condivisa** VirtualBox | Sul server: `sudo apt install virtualbox-guest-utils`; in VirtualBox: Impostazioni → Cartelle condivise → nome `condivisa`, *Montaggio automatico*; poi `sudo bash AO-LRAT.sh --output /media/sf_condivisa` | VM VirtualBox; installa però un pacchetto in più sul server |
| **Chiavetta USB** | Dispositivi → USB nella finestra della VM, poi `sudo mount /dev/sdb1 /mnt` e copia | Server senza rete verso il PC |

#### Copia con scp

`scp` (*secure copy*) copia file attraverso una connessione SSH cifrata. Va lanciato **sul PC**
(prompt `C:\Users\nome>` o `PS C:\Users\nome>` su Windows, terminale locale su Linux/macOS),
**non** nella sessione SSH del server (prompt `utente@server:~$`): è il PC che va a prendere i file.

```
scp -r <utente>@<indirizzo-server>:/home/<utente>/AO-LRAT-<nome>-<data> .
```

| Parte | Significato |
|---|---|
| `scp` | Programma di copia via SSH (incluso in Windows 10/11, Linux e macOS) |
| `-r` | Ricorsivo: copia la cartella con tutto il contenuto, sottocartelle comprese |
| `<utente>@<indirizzo-server>` | Utente e indirizzo del server; la password richiesta è quella di questo utente |
| `:` | Indica che il percorso che segue è **sul computer remoto** |
| `/home/<utente>/AO-LRAT-…` | Percorso della cartella sul server (lo stampa lo script alla fine) |
| `.` | Destinazione: la cartella corrente del PC. **Lo spazio e il punto finale sono obbligatori** |

Regola: `scp ORIGINE DESTINAZIONE`; il lato con `utente@host:` è quello remoto. Per la direzione
opposta (dal PC al server): `scp AO-LRAT.sh <utente>@<indirizzo-server>:/tmp/`. Porta diversa da 22:
`scp -P 2222 …` (P maiuscola).

Su Windows, per aprire subito la cartella copiata:

```
cd $env:USERPROFILE                  (PowerShell; nel Prompt dei comandi: cd %USERPROFILE%)
scp -r <utente>@<indirizzo-server>:/home/<utente>/AO-LRAT-<nome>-<data> .
explorer AO-LRAT-<nome>-<data>
```

---

## 9. Struttura del repository e funzionamento

```
AO-LRAT/
├── AO-LRAT.sh                  script unico (Bash + analisi in Python, libreria standard)
├── windows/AO-LRAT-remoto.bat  lanciatore per Windows (modalità da fuori)
├── ao-lrat.conf.example       modello di configurazione da copiare in ao-lrat.conf e compilare
├── README.md
├── .gitattributes             "a capo" LF per .sh e CRLF per .bat su ogni sistema
└── .gitignore                 esclude ao-lrat.conf (dati personali) e le cartelle dei risultati
```

Fasi di `AO-LRAT.sh`:

1. **Rilevamento** della distribuzione da `/etc/os-release` (`ID`, `ID_LIKE`) e scelta del gestore pacchetti.
2. **Installazione** di ciò che manca (EPEL su RHEL e derivate), download di Lynis, aggiornamento delle
   firme ClamAV e del database rkhunter, creazione della baseline rkhunter. L'elenco dei pacchetti
   aggiunti viene salvato per `--pulisci`.
3. **Raccolta dati** dalle fonti, con output a schermo e copia in `output-grezzi/`.
4. **Analisi del rischio** in Python: lettura degli output, assegnazione di impatto e probabilità,
   calcolo del rischio, generazione di tabella, CSV, Markdown e .docx (scritto direttamente in formato
   Office Open XML, senza pandoc né altre dipendenze).
5. **Pulizia** facoltativa.

---

## 10. Problemi comuni

| Sintomo | Causa | Soluzione |
|---|---|---|
| Nei comandi incollati compaiono `^[[200~`, `^[[201~` o una `~` finale (es. `Opzione sconosciuta: --reinstalla~`) | *Bracketed paste*: il terminale invia segnali di inizio/fine incolla che la shell non interpreta | `bind 'set enable-bracketed-paste off'` (per sempre: `echo 'set enable-bracketed-paste off' >> ~/.inputrc`); incollare una riga alla volta e controllare la riga prima di Invio |
| Ctrl+V non incolla | Vecchio Prompt dei comandi di Windows | Clic destro per incollare, oppure Proprietà → Opzioni → *Usa CTRL+MAIUSC+C/V*; meglio usare **Windows Terminal** |
| Nella finestra di VirtualBox non si riesce a incollare | La console della VM non condivide gli appunti | Lavorare in SSH dal PC: `ssh <utente>@<indirizzo-server>` |
| `scp` risponde con `usage: scp …` | Manca la destinazione | Aggiungere ` .` (spazio e punto) alla fine |
| `scp: command not found`, oppure i file non arrivano sul PC | `scp` lanciato sul server invece che sul PC | `exit` dalla sessione SSH e rilanciare dal prompt di Windows |
| I file copiati "non sono sul Desktop" | Con OneDrive il Desktop visibile è `C:\Users\nome\OneDrive\Desktop` | Copiare in `%USERPROFILE%` e aprire con `explorer` (vedi sezione 8) |
| `cd %USERPROFILE%` non funziona | In PowerShell la sintassi è diversa | `cd $env:USERPROFILE` |
| `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!` | La VM è stata reinstallata con lo stesso IP e ha una nuova chiave SSH | Verificare che l'impronta sia quella del proprio server, poi `ssh-keygen -R <indirizzo-server>` |
| `Permission denied` con ssh/scp | Password errata (spesso per layout di tastiera diverso al momento della creazione) | Reimpostarla dalla console della VM: `sudo passwd utente` |
| `wget` scarica un file che inizia con `404: Not Found` | URL errato o repository privato | Verificare nome e visibilità del repository; controllare con `head -3 AO-LRAT.sh` |
| `bad interpreter` o `$'\r': command not found` | Il file è passato da Windows con gli "a capo" CRLF | `sed -i 's/\r$//' AO-LRAT.sh` (non serve se scaricato da GitHub) |
| Lunga pausa dopo `[ Rootkit Hunter version 1.4.6 ]` o durante le firme ClamAV | Creazione della baseline rkhunter e download di ~300 MB di firme | Attendere; verificare da un'altra sessione con `ps aux \| grep -E 'rkhunter\|freshclam'` |
| La VM si blocca con `rcu_preempt detected stalls on CPUs` | VirtualBox sopra Hyper-V (WSL2) con più vCPU | Impostare **1 vCPU**, oppure avviare Windows senza Hyper-V (`bcdedit /set hypervisorlaunchtype off`) |
| Lynis o ClamAV sembrano bloccati | Scansioni lunghe su VM lente | L'output è mostrato a schermo; ClamAV può richiedere 10–30 minuti (`--no-clamav` per saltarlo) |

---

## 11. Limiti noti

- Impatto e probabilità sono **stime basate su regole fisse**: vanno validate da un analista in base al
  ruolo della macchina e ai dati trattati.
- Nmap è eseguito **dall'interno** (localhost): la vista di un attaccante esterno richiede una scansione
  da un'altra macchina (`nmap -sV -p- <ip>` da Kali o dal PC).
- OVAL controlla solo i pacchetti del gestore della distribuzione: software installato a mano, Snap,
  Flatpak e container non sono coperti. Su distribuzioni senza OVAL ufficiale (Rocky, Fedora, Mint,
  Arch…) le vulnerabilità sono stimate dagli aggiornamenti in sospeso.
- rkhunter non ha nuove versioni dal 2018: non riconosce i rootkit più recenti.
- Gli strumenti installati **modificano la macchina analizzata** (pacchetti in più, servizio di
  aggiornamento di ClamAV): usare uno snapshot o `--pulisci`.
- Su Arch `pacman -Sy` aggiorna gli indici senza aggiornare il sistema (aggiornamento parziale).
- La versione 2.0 (multi-distribuzione e calcolo del rischio) è stata verificata con simulazioni dei
  gestori pacchetti e degli strumenti per Ubuntu, Debian, Rocky, AlmaLinux, Fedora, openSUSE, Arch e Mint;
  va confermata su VM reali di ogni famiglia. La versione precedente è stata usata su Ubuntu Server 26.04.

---

## 12. Sviluppi futuri

- **Punteggio di conformità XCCDF** di OpenSCAP (profilo CIS Level 1 / ANSSI / STIG) come percentuale nel riepilogo.
- **Probabilità basata su dati reali**: punteggio **EPSS** (probabilità di sfruttamento) e catalogo
  **CISA KEV** (vulnerabilità sfruttate attivamente) per le CVE trovate da OVAL; impatto da **CVSS** (NVD).
- **Scansione Nmap dall'esterno** in modalità `--remoto`, dal PC dell'operatore verso il server.
- **Confronto tra due assessment** (prima/dopo l'hardening) con evidenza dei rischi risolti e nuovi.
- **Profilo di contesto** (es. `--contesto web|database|workstation`) per pesare diversamente gli impatti.
- **Più macchine in parallelo** (elenco di host o inventario Ansible) con report riepilogativo.
- Report **HTML** interattivo ed export **JSON** per integrazione con SIEM/dashboard.
- OVAL per altre distribuzioni (Rocky Linux, Oracle Linux) e supporto completo ad Alpine e Gentoo.
- Rimedio guidato: generazione di uno script di hardening per i rischi selezionati.

---

## 13. Riferimenti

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
