# AO-LRAT — AO Linux Risk Assessment Tool

`AO-LRAT.sh` esegue in automatico un **risk assessment di una macchina Linux**. Raccoglie dati da
più fonti (strumenti di terze parti e controlli di sistema), assegna a ogni problema rilevato un
**impatto** e una **probabilità** e calcola

> **RISCHIO = IMPATTO × PROBABILITÀ**   (scale 1–5, rischio 1–25)

Il risultato è una **tabella dei rischi ordinata**, mostrata a schermo e salvata in un **report a
semaforo** (HTML, con spiegazioni in linguaggio semplice), in un **report Word (.docx)** e in **CSV**.

L'assessment si lancia **dentro la macchina** oppure **da fuori**: lo script entra da solo nel server
via SSH, verifica di essere integro (SHA-256), esegue l'analisi, riporta i risultati sul PC e ripulisce
il server. La prima volta fa poche domande (configurazione guidata); poi parte con un solo comando.

| Tabella dei rischi a schermo | Report a semaforo (HTML) |
|---|---|
| ![Tabella dei rischi nel terminale](docs/screenshot-terminale.png) | ![Report a semaforo](docs/screenshot-report.png) |

*Le immagini e i file in `esempi/` sono generati con i dati simulati dei test (sezione 10), non provengono da una macchina reale.*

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
9. [Considerazioni di sicurezza](#9-considerazioni-di-sicurezza)
10. [Test automatici ed esempi](#10-test-automatici-ed-esempi)
11. [Struttura del repository e funzionamento](#11-struttura-del-repository-e-funzionamento)
12. [Problemi comuni](#12-problemi-comuni)
13. [Limiti noti](#13-limiti-noti)
14. [Sviluppi futuri](#14-sviluppi-futuri)
15. [Riferimenti](#15-riferimenti)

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
| Privilegi | Utente **root** o utente con **sudo** (senza `sudo` davanti lo script si rilancia da solo con `sudo`) |
| Rete | Accesso a **internet** (repository dei pacchetti, GitHub per Lynis, server OVAL del vendor, firme ClamAV). Servono DNS funzionante e, se presente, proxy configurato per il gestore pacchetti |
| Spazio su disco | Circa **1,5 GB** libero in `/var` alla prima esecuzione (database ClamAV ~300 MB, definizioni OVAL, pacchetti); il controllo preliminare lo verifica |
| RAM | **2 GB** consigliati (ClamAV carica le firme in memoria); con meno il controllo preliminare avvisa e conviene `--no-clamav` |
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

Pacchetti installati (solo se mancano): `chkrootkit`, `rkhunter`, `clamav` (+ `freshclam`), `openscap-scanner`/`openscap-utils`,
`nmap` e strumenti di base (`curl`, `tar`, `gzip`, `bzip2`, `iproute2`, `python3`). Non servono pandoc né
librerie Python: i report Word e HTML sono generati con la sola libreria standard.
**Lynis** non viene installato: l'ultima versione viene scaricata da GitHub in `/opt/ao-lrat/lynis` ed
eseguita da lì.

### PC dell'operatore (solo per l'uso da fuori)

| Sistema | Cosa serve |
|---|---|
| Linux / macOS / WSL | `git` (oppure `curl` per l'installatore), `bash` 4+, `ssh`, `scp`, `sha256sum`/`shasum` (di solito già presenti) |
| Windows | **Git per Windows** (per `git clone`), **client OpenSSH** (già incluso in Windows 10/11; altrimenti Impostazioni → App → Funzionalità facoltative → *Client OpenSSH*) `certutil` (incluso in Windows) e il lanciatore `windows/AO-LRAT-remoto.bat` del repository |

Dati da inserire (una sola volta, nella configurazione guidata): **utente e indirizzo del server**,
porta SSH se diversa da 22. A ogni esecuzione: **password SSH** (o chiave) e **password sudo**.

---

## 3. Installazione e avvio (passo passo)

### 3.1 Preparare la macchina da analizzare

1. Verificare di avere un utente con **sudo** e l'accesso a **internet**:
   ```bash
   sudo -v && ping -c1 github.com
   ```
2. Annotare l'**indirizzo IP** della macchina (serve per l'uso da fuori e per scaricare il report dal browser):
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
   Se SSH viene attivato solo per l'assessment, va disattivato alla fine (sezione 9).

4. Consigliato su una VM: fare uno **snapshot** prima del primo assessment (sezione 5).

### 3.2 Metodo A – dentro la macchina, con git clone

```bash
git clone https://github.com/Leviathan1987/AO-LRAT.git
cd AO-LRAT
bash AO-LRAT.sh
```

Se `git` non è installato: `sudo apt install -y git` (Debian/Ubuntu), `sudo dnf install -y git`
(RHEL/Fedora), `sudo zypper install -y git` (SUSE), `sudo pacman -S git` (Arch).

Alla prima esecuzione parte la **configurazione guidata** (punto 3.6): ogni domanda ha un valore
predefinito, quindi per questo metodo basta premere **Invio** a ciascuna. Lo script si rilancia
da solo con `sudo` (chiede la password), controlla rete, spazio e memoria, installa ciò che manca ed
esegue l'assessment. Le volte successive basta `bash AO-LRAT.sh` dalla cartella `AO-LRAT`
(per aggiornare prima: `git pull`).

### 3.3 Metodo rapido – installatore con un solo comando (facoltativo)

In alternativa al Metodo A, senza bisogno di git:

```bash
curl -fsSL https://raw.githubusercontent.com/Leviathan1987/AO-LRAT/main/install.sh | bash
```

L'installatore (`install.sh`, nel repository) scarica AO-LRAT in `~/.local/share/ao-lrat`, crea il
comando **`ao-lrat`** in `~/.local/bin` (aggiungendolo al PATH se serve) e propone di avviare subito il
primo assessment. Lavora solo nella home dell'utente, senza root. Da quel momento, da qualsiasi
cartella:

| Comando | Effetto |
|---|---|
| `ao-lrat` | Assessment con la configurazione salvata |
| `ao-lrat --aggiorna` | Scarica l'ultima versione da GitHub |
| `ao-lrat --disinstalla` | Rimuove il comando (e, a richiesta, la cartella di installazione) |

Dopo un `git clone` lo stesso installatore si usa così: `bash install.sh` (collega il comando al
repository clonato invece di scaricarne un altro).

> **Nota di sicurezza.** `curl … | bash` esegue subito il file scaricato. Chi preferisce leggerlo
> prima: `curl -fsSL https://raw.githubusercontent.com/Leviathan1987/AO-LRAT/main/install.sh -o install.sh`,
> poi `less install.sh`, poi `bash install.sh`.

### 3.4 Metodo B – da fuori, con Linux, macOS o WSL

Sul **PC dell'operatore** (non sul server):

```bash
git clone https://github.com/Leviathan1987/AO-LRAT.git
cd AO-LRAT
bash AO-LRAT.sh
```

Alla prima esecuzione rispondere **2** (un altro computer) e inserire utente, indirizzo e porta del
server; le volte successive basta `bash AO-LRAT.sh`. In alternativa, senza configurazione:
`bash AO-LRAT.sh --remoto <utente>@<indirizzo-server>`.

Lo script usa una sola connessione SSH (la password SSH viene chiesta una volta), copia sé stesso in
`/tmp` sul server, **confronta l'impronta SHA-256** con quella del PC e solo se coincide lo esegue con
`sudo` (viene chiesta la password sudo). Alla fine scarica i risultati, **cancella `/tmp/AO-LRAT.sh`**
dal server e indica il report a semaforo da aprire. Cartella dei risultati: `./risultati/` dentro il
repository clonato (oppure `~/AO-LRAT-risultati`, o quella scelta nella configurazione).

### 3.5 Metodo C – da fuori, con Windows

Requisiti sul PC: **Git per Windows** (`winget install --id Git.Git -e`, oppure da
<https://git-scm.com/download/win>) e il **client OpenSSH**, già presente in Windows 10/11.

In PowerShell o nel Prompt dei comandi:

```
git clone https://github.com/Leviathan1987/AO-LRAT.git
cd AO-LRAT
windows\AO-LRAT-remoto.bat
```

Alla prima esecuzione il lanciatore chiede utente, indirizzo e porta del server e le altre
impostazioni (Invio = valore predefinito), poi parte; le volte successive basta rilanciarlo (anche con doppio
clic). Usa **lo script del repository clonato**, ne verifica l'impronta SHA-256 sul server prima di
eseguirlo, porta i risultati in `windows\risultati\`, ripulisce il server e apre il **report a
semaforo** nel browser. In alternativa, senza configurazione:
`windows\AO-LRAT-remoto.bat <utente>@<indirizzo-server> -p 2222 --completo --no-clamav --anonimo`.

### 3.6 Configurazione guidata

Nel repository non ci sono dati di nessun utente. **Alla prima esecuzione** lo script (o il
lanciatore Windows) fa poche domande, salva le risposte in `ao-lrat.conf` accanto allo script e avvia
subito l'assessment. Dalle volte successive le domande ricompaiono **già compilate** con le risposte date (basta Invio); chi preferisce che lo script parta subito risponde **n** all'ultima domanda.

In modalità locale, subito dopo la scelta del computer, viene eseguito il **controllo preliminare**
(internet, spazio libero in `/var`, memoria), **una volta sola**: dopo il passaggio a sudo vengono
segnalati solo eventuali problemi bloccanti. Se memoria o spazio non bastano per ClamAV, con il
profilo rapido la domanda "Saltare ClamAV?" propone già **sì**. In modalità remota il controllo viene
fatto sul server, prima dell'installazione.

Le domande sono sempre tutte mostrate, ciascuna con il suo valore predefinito tra parentesi quadre:
premendo solo Invio si accetta il valore proposto.

| Domanda | Chiave salvata | Default (Invio) |
|---|---|---|
| Quale computer analizzare: **1** = quello su cui si sta scrivendo (si sceglie dentro il server/VM), **2** = un altro computer via SSH (si sceglie dal proprio PC) | `MODALITA` | 1 (`locale`) |
| Utente SSH, indirizzo e porta del server (solo se 2) | `SERVER_UTENTE`, `SERVER_INDIRIZZO`, `SERVER_PORTA` | — obbligatori, porta 22 |
| Profilo: 1 rapido, 2 completo | `PROFILO` | `rapido` |
| Cartella dei risultati (sul PC se remoto, sulla macchina se locale) | `CARTELLA_RISULTATI_PC` / `CARTELLA_OUTPUT_SERVER` | `./risultati` (o `~/AO-LRAT-risultati`) / home dell'utente |
| Nome della macchina nel report | `ETICHETTA` | Nome host (`macchina` se anonimo) |
| Report anonimo, senza nome host, IP e utente | `ANONIMO` | no |
| Saltare del tutto ClamAV (**solo profilo rapido**: con il completo ClamAV è sempre incluso) | `NO_CLAMAV` | no |
| Rimuovere gli strumenti a fine assessment | `PULISCI` | no |
| Offrire il download del report dal browser (solo locale) | `CONDIVIDI` | sì (`chiedi`) |
| Fare le domande **a ogni avvio** | `CHIEDI_SEMPRE` | sì |

Rifacendo la configurazione, i valori predefiniti diventano le risposte date la volta precedente.

Con **`CHIEDI_SEMPRE=si`** (predefinito) le domande vengono riproposte a ogni avvio, già compilate
con le risposte precedenti: basta Invio per confermarle o si cambia solo quella che serve (utile se si
analizzano macchine diverse o si alterna tra i due profili). Rispondendo **n** all'ultima domanda,
dalle volte successive lo script parte subito; le domande si possono comunque rifare con
`--configura` (e lì rimettere **s**).

Come scegliere il profilo:

| Profilo | Durata | Cosa controlla | Quando usarlo |
|---|---|---|---|
| **rapido** | 5–15 min | Nmap sulle 1000 porte più usate; ClamAV su `/home /root /tmp /var/tmp /dev/shm`, dove di solito finisce il malware | Prima valutazione, assessment ripetuti spesso, verifica dopo una correzione |
| **completo** | 20–45 min | Nmap su tutte le 65 535 porte; ClamAV **sempre incluso**, anche su `/etc /opt /srv /usr/local` (con poca memoria è più lento) | Valutazione finale, server in produzione, sospetto di compromissione |

Lynis, OpenSCAP/OVAL, aggiornamenti, firewall, chkrootkit e rkhunter girano allo stesso modo in
entrambi i profili.

- Per cambiare le risposte: `bash AO-LRAT.sh --configura` (Windows: `windows\AO-LRAT-remoto.bat --configura`).
- Il file si può anche compilare a mano partendo dal modello commentato `ao-lrat.conf.example`.
- `ao-lrat.conf` è **escluso da git** e creato con permessi `600`: i dati personali non finiscono nel
  repository. Viene letto in modo sicuro (solo chiavi note, nessun codice eseguito).
- Le opzioni da riga di comando (sezione 4) prevalgono sempre sul file.
- Nei comandi di questo README `<utente>`, `<indirizzo-server>` e `<nome>` sono segnaposto da
  sostituire con i propri valori.

### 3.7 Aggiornare, ripartire da zero, rimuovere

| Obiettivo | Comandi (sulla macchina dove si trova la cartella `AO-LRAT`) | Note |
|---|---|---|
| **Controllare la versione** | `bash AO-LRAT.sh --versione` | Deve corrispondere all'ultima versione del repository |
| **Aggiornare** mantenendo le risposte | `cd ~/AO-LRAT && git pull` | `ao-lrat.conf` è escluso da git: le risposte date restano |
| **Rifare solo le domande** | `bash AO-LRAT.sh --configura` | — |
| **Ripartire da zero** (copia nuova, nessuna risposta salvata) | `cd ~ && rm -rf ~/AO-LRAT && git clone https://github.com/Leviathan1987/AO-LRAT.git` | Necessario se la cartella è stata clonata con una versione vecchia: `git clone` **non** sovrascrive una cartella esistente |
| **Cancellare i risultati** degli assessment | `rm -rf ~/AO-LRAT-<nome>-*` (e, sul PC, `risultati/` o `windows\risultati\`) | I report descrivono le debolezze della macchina: eliminarli quando non servono più |
| **Rimuovere gli strumenti** installati | `sudo bash AO-LRAT.sh --pulisci` | Toglie i pacchetti aggiunti dallo script e `/opt/ao-lrat`; in alternativa ripristinare lo snapshot |
| **Rimuovere il comando** `ao-lrat` | `ao-lrat --disinstalla` | Solo se installato con `install.sh` |

`<nome>` è il nome della macchina usato nel report (nome host o etichetta scelta). Su Windows la
copia vecchia si cancella con `Remove-Item -Recurse -Force $HOME\AO-LRAT` (PowerShell) prima del nuovo
`git clone`.

### 3.8 Cosa aspettarsi

| Fase | Cosa succede | Durata tipica |
|---|---|---|
| Controllo preliminare | Verifica internet, spazio libero in `/var`, memoria (in locale già durante la configurazione guidata, prima della scelta del profilo); spiega cosa manca e si ferma solo se l'assessment non potrebbe riuscire | secondi |
| Installazione (solo la prima volta) | Pacchetti mancanti, EPEL su RHEL e derivate, Lynis da GitHub, baseline rkhunter | 3–10 min |
| Aggiornamento dati | Firme ClamAV, database rkhunter, definizioni OVAL: **solo se più vecchi di un giorno** | 0–5 min |
| `[1/8]` … `[8/8]` | Le otto fasi dell'assessment, ciascuna con tempo trascorso e durata tipica | **5–15 min** (rapido), **20–45 min** (completo) |
| Fine | Riepilogo e tabella dei rischi a schermo, percorso dei report; in locale proposta di scaricarli dal browser | — |

---

## 4. Opzioni

| Opzione | Effetto |
|---|---|
| *(nessuna)* | Prima volta: configurazione guidata. Poi: assessment in locale o sul server, secondo `ao-lrat.conf` |
| `--rapido` | Profilo rapido (predefinito): Nmap sulle 1000 porte principali, ClamAV su `/home /root /tmp /var/tmp /dev/shm` |
| `--completo` | Profilo completo: Nmap su tutte le 65 535 porte, ClamAV sempre incluso e anche su `/etc /opt /srv /usr/local` (ignora `NO_CLAMAV` di `ao-lrat.conf`) |
| `--no-clamav` | Salta ClamAV (da riga di comando vale anche con `--completo`) |
| `--remoto <utente>@<server>` | Assessment di un altro computer via SSH; senza argomento usa `SERVER_UTENTE` e `SERVER_INDIRIZZO` di `ao-lrat.conf` |
| `-p`, `--porta N` | Porta SSH per `--remoto` (default 22) |
| `--locale` | Assessment di questo computer anche se `ao-lrat.conf` indica `remoto` |
| `--configura` | Rifà la configurazione guidata |
| `--condividi` / `--no-condividi` | A fine assessment locale avvia / non propone il download del report dal browser |
| `--etichetta NOME` | Usa `NOME` al posto del nome host in cartelle, file e report |
| `--anonimo` | Report senza nome host, indirizzi IP e utente |
| `--output /cartella` | Cartella dei risultati sul computer analizzato (es. `/media/sf_condivisa` di VirtualBox) |
| `--pulisci` | A fine assessment **rimuove i pacchetti installati dallo script** e `/opt/ao-lrat` |
| `--solo-installazione` | Installa gli strumenti e si ferma |
| `--reinstalla` | Ripete l'installazione anche se gli strumenti ci sono già |
| `--aggiorna` | Scarica l'ultima versione di AO-LRAT (git pull, oppure archivio da GitHub) |
| `--disinstalla` | Rimuove il comando `ao-lrat` creato da `install.sh` |
| `--config FILE` | Usa un file di configurazione diverso da `ao-lrat.conf` |
| `--non-interattivo` | Nessuna domanda e nessun file di configurazione letto (automazioni; usato dallo script stesso sul server remoto) |
| `--versione`, `--help` | Versione e istruzioni |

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

Per una prova veloce basta il profilo predefinito (rapido); per la valutazione completa
`--completo`.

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

## 7. Output

Cartella `AO-LRAT-<nome>-<data>/` (nella home dell'utente che ha usato sudo, o in `--output`), con
permessi **700** (solo il proprietario):

| File | Contenuto |
|---|---|
| `report.html` | **Report a semaforo**: giudizio complessivo (rosso / giallo / verde), conteggio per livello, i 5 rischi più importanti spiegati (*cosa significa, perché è pericoloso, come risolvere*), tabella completa filtrabile per livello e con ricerca, fonti e limiti. Si apre con qualsiasi browser, anche senza internet |
| `report-<nome>-<data>.docx` | **Report Word**: dati della macchina, riepilogo, metodo, tabella dei rischi colorata per livello con contromisure, stato delle fonti, limiti |
| `rischi.csv` | Tabella dei rischi (separatore `;`, apribile con Excel) |
| `oval-report.html` | Dettaglio completo delle vulnerabilità OVAL (se disponibile) |
| `output-grezzi/` | Output originali di ogni fonte (Lynis, OVAL, ss, Nmap, firewall, SSH, chkrootkit, rkhunter, ClamAV, aggiornamenti) |

Durante l'esecuzione l'output di ogni strumento è mostrato a schermo; alla fine compare la tabella dei
rischi principali. Il log completo (permessi 600) è in `/var/log/ao-lrat.log`.

---

## 8. Consultare e recuperare i risultati

### Sul computer analizzato

```bash
cd ~/AO-LRAT-<nome>-<data>
column -s';' -t < rischi.csv | less -S        # tabella dei rischi in colonne
grep -E ';(Critico|Alto);' rischi.csv         # solo rischi critici e alti
ls output-grezzi/                             # output originali degli strumenti
```

### Portare i risultati sul PC

| Metodo | Come | Quando usarlo |
|---|---|---|
| **Automatico** | Lanciare l'assessment da fuori (Metodi B e C, sezione 3) | Sempre, se il server ha SSH: i risultati arrivano sul PC e il report si apre da solo |
| **Dal browser** | A fine assessment locale rispondere **Invio** a *"Vuoi scaricare il report sul tuo PC dal browser?"* e aprire sul PC il link mostrato, es. `http://192.168.56.x:8000/<codice>/` | Assessment fatto dentro la VM, senza usare comandi sul PC |
| **scp** dal PC | Vedi sotto | Quando il browser non raggiunge la macchina |
| **Cartella condivisa** VirtualBox | Sul server `sudo apt install virtualbox-guest-utils`; in VirtualBox: Impostazioni → Cartelle condivise → nome `condivisa`, *Montaggio automatico*; poi `bash AO-LRAT.sh --output /media/sf_condivisa` | VM VirtualBox (installa un pacchetto in più sulla VM) |

Il download dal browser avvia un piccolo server web temporaneo: ascolta solo sull'indirizzo di rete
della macchina, serve **solo** la cartella dei risultati, risponde solo al link con il **codice
casuale**, apre la porta nel firewall (ufw/firewalld) solo per quel tempo e si spegne premendo Invio
o comunque dopo **15 minuti**. Dalla pagina si scarica tutto in un unico ZIP o i singoli file.

#### Copia con scp

`scp` (*secure copy*) copia file attraverso una connessione SSH cifrata. Va lanciato **sul PC**
(prompt `C:\Users\<nome>>` o `PS C:\Users\<nome>>` su Windows, terminale locale su Linux/macOS),
**non** nella sessione SSH del server (prompt `<utente>@<server>:~$`): è il PC che va a prendere i file.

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

Regola: `scp ORIGINE DESTINAZIONE`; il lato con `<utente>@<host>:` è quello remoto. Porta diversa da
22: `scp -P 2222 …` (P maiuscola). Su Windows, per aprire subito la cartella copiata:
`explorer AO-LRAT-<nome>-<data>`.

---

## 9. Considerazioni di sicurezza

Uno strumento di risk assessment va valutato anch'esso come fonte di rischio. Cosa comporta AO-LRAT
e come lo mitiga:

| Aspetto | Rischio | Mitigazione in AO-LRAT | Cosa fare |
|---|---|---|---|
| **Server SSH** richiesto dall'uso da fuori | Se attivato solo per l'assessment, aggiunge un servizio esposto | Lo script rileva un SSH attivato da 7 giorni o meno, lo segnala nel report e ricorda come disattivarlo | A fine lavoro: `sudo systemctl disable --now ssh` (RHEL/SUSE/Arch: `sshd`) |
| **Esecuzione con root** di un file copiato via rete | Un file alterato verrebbe eseguito come root sul server | Impronta **SHA-256** calcolata sul PC e verificata sul server **prima** dell'esecuzione; se non coincide l'esecuzione è annullata e il file cancellato | Usare lo script del repository clonato (il lanciatore Windows non scarica codice da internet) |
| File temporanei sul server | Tracce dello strumento in `/tmp` e nella home | `/tmp/AO-LRAT.sh` e `~/AO-LRAT-ultimo` vengono **cancellati** a fine esecuzione | — |
| **Report** con l'elenco delle debolezze | Chi li legge sa dove attaccare | Cartelle dei risultati con permessi **700**, log e configurazione **600**, opzione `--anonimo` | Non pubblicare i report (né nel repository: `risultati/` è in `.gitignore`) |
| Download del report dal browser | Porta aperta temporaneamente | Solo indirizzo di rete locale, solo la cartella dei risultati, link con codice casuale, chiusura dopo l'uso o 15 minuti, regola firewall rimossa | Usarlo solo su reti fidate; `--no-condividi` per disattivarlo |
| **Strumenti installati** | Pacchetti in più e servizio di aggiornamento ClamAV (`clamav-freshclam`) sulla macchina analizzata | Elenco dei pacchetti aggiunti salvato; `--pulisci` li rimuove; Lynis eseguito da `/opt/ao-lrat` senza installazione; nessun pandoc o libreria esterna | Snapshot prima dell'assessment oppure `--pulisci` |
| `curl … \| bash` (installatore) | Esecuzione di codice scaricato senza leggerlo | Solo HTTPS dal repository ufficiale, installatore breve e senza root | Variante "leggi prima di eseguire" nella sezione 3.3 |
| Configurazione | Indirizzo e utente del server su disco | `ao-lrat.conf` con permessi 600, escluso da git, nessuna password salvata | — |

---

## 10. Test automatici ed esempi

```bash
bash test/esegui-test.sh
```

I test simulano le distribuzioni (file `os-release` finti), i gestori pacchetti, gli strumenti di
sicurezza e SSH con piccoli programmi di prova che restituiscono output realistici. Girano in una
cartella temporanea, **senza root e senza modificare il sistema**, e verificano (46 prove):
rilevamento di 8 distribuzioni e rifiuto di quelle non supportate, EPEL, report Word/HTML/CSV validi,
**rischio = impatto × probabilità su ogni riga**, profili rapido e completo, report anonimo,
configurazione guidata (tutte le domande, risposte salvate, seconda esecuzione senza domande, domande a ogni avvio con `CHIEDI_SEMPRE`, controllo preliminare prima del profilo e mostrato una sola volta, ClamAV sconsigliato con poca memoria nel profilo rapido e sempre incluso nel completo, permessi 600), modalità remota con verifica
SHA-256, **blocco di uno script alterato**, pulizia del server, download dal browser (accesso senza
codice e tentativi di uscire dalla cartella rifiutati).

I test verificano la logica dello script; non sostituiscono la prova su macchine reali.

La cartella `esempi/` contiene un **report di esempio** (HTML, Word, CSV e output del terminale)
generato con gli stessi dati simulati: `bash test/esegui-test.sh --esempio esempi` lo rigenera.

---

## 11. Struttura del repository e funzionamento

```
AO-LRAT/
├── AO-LRAT.sh                  script unico (Bash + analisi in Python, solo libreria standard)
├── install.sh                  installatore del comando ao-lrat (facoltativo)
├── windows/AO-LRAT-remoto.bat  lanciatore per Windows (uso da fuori)
├── ao-lrat.conf.example        modello di configurazione (la guidata crea ao-lrat.conf)
├── test/esegui-test.sh         test automatici con simulatori
├── esempi/                     report di esempio (dati simulati)
├── docs/                       immagini del README
├── README.md
├── .gitattributes             "a capo" LF per .sh e CRLF per .bat su ogni sistema
└── .gitignore                 esclude ao-lrat.conf (dati personali) e le cartelle dei risultati
```

Fasi di `AO-LRAT.sh`:

1. **Configurazione**: lettura di `ao-lrat.conf` o configurazione guidata; scelta tra locale e remoto.
2. **Modalità remota** (se scelta): connessione SSH, copia, verifica SHA-256, esecuzione con sudo, recupero, pulizia.
3. **Rilevamento** della distribuzione da `/etc/os-release` (`ID`, `ID_LIKE`) e scelta del gestore pacchetti.
4. **Controllo preliminare**: internet, spazio, memoria.
5. **Installazione** di ciò che manca (EPEL su RHEL e derivate), Lynis da GitHub, baseline rkhunter;
   elenco dei pacchetti aggiunti salvato per `--pulisci`.
6. **Aggiornamento dei dati** (firme, database, OVAL) solo se più vecchi di un giorno.
7. **Raccolta dati** dalle fonti in 8 fasi numerate, con output a schermo e copia in `output-grezzi/`.
8. **Analisi del rischio** in Python: impatto, probabilità, rischio; tabella a schermo, CSV, Word e
   HTML scritti con la sola libreria standard (nessuna dipendenza esterna).
9. **Consegna**: permessi, pulizia facoltativa, download dal browser facoltativo.

---

## 12. Problemi comuni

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
| `git clone` dà `fatal: could not create work tree dir 'AO-LRAT': No such file or directory` | La cartella `AO-LRAT` è stata cancellata mentre il terminale era al suo interno: la cartella corrente non esiste più | Tornare nella home con `cd ~` e ripetere `git clone` |
| L'output non corrisponde al README (es. compare `FASE 4`, manca `report.html`, non fa le domande) | Nella cartella c'è ancora una copia clonata con una versione precedente; `git clone` non l'ha sovrascritta | Ripartire da zero (sezione 3.7) e controllare con `bash AO-LRAT.sh --versione` |
| `bash AO-LRAT.sh` dà `syntax error near unexpected token` e il file inizia con `<!DOCTYPE html>` | È stata scaricata la pagina web di GitHub (es. `wget https://github.com/...`) invece dello script | Usare `git clone` (sezione 3) oppure l'indirizzo `raw.githubusercontent.com`; controllare con `head -1 AO-LRAT.sh` |
| `bad interpreter` o `$'\r': command not found` | Il file è passato da Windows con gli "a capo" CRLF | `sed -i 's/\r$//' AO-LRAT.sh` (non serve se scaricato da GitHub) |
| Lunga pausa alla prima esecuzione (baseline rkhunter, firme ClamAV) | Calcolo dell'impronta dei file di sistema e download di ~300 MB di firme, solo la prima volta | Attendere; dalle volte successive firme e database vengono riscaricati solo se più vecchi di un giorno |
| La VM si blocca con `rcu_preempt detected stalls on CPUs` | VirtualBox sopra Hyper-V (WSL2) con più vCPU | Impostare **1 vCPU**, oppure avviare Windows senza Hyper-V (`bcdedit /set hypervisorlaunchtype off`) |
| Lynis o ClamAV sembrano bloccati | Scansioni lunghe su VM lente | Ogni fase mostra `[n/8]`, il tempo trascorso e la durata tipica; il profilo rapido (predefinito) limita ClamAV alle cartelle a rischio, `--no-clamav` lo salta |
| Il link per scaricare il report non si apre dal PC | Il PC non è sulla stessa rete della macchina (es. solo NAT in VirtualBox) | Usare la scheda *solo host* oppure `scp` (sezione 8) |
| `ao-lrat: command not found` dopo l'installatore | Il terminale è stato aperto prima che `~/.local/bin` entrasse nel PATH | `source ~/.bashrc` oppure aprire un nuovo terminale |

---


---

## 13. Limiti noti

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
- La versione 2.3 è stata verificata con i test automatici (sezione 10) per Ubuntu, Debian, Rocky,
  AlmaLinux, Fedora, openSUSE, Arch e Mint; l'uso su macchine reali va confermato per ogni famiglia.
  Il lanciatore Windows non è coperto dai test automatici.

---

## 14. Sviluppi futuri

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

## 15. Riferimenti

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
