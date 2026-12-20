# AO-LRAT — Guida di consultazione

Dettagli non necessari per il primo utilizzo. Le istruzioni per installare e avviare lo strumento sono
nel [README](../README.md).

## Indice

1. [Opzioni da riga di comando](#1-opzioni-da-riga-di-comando)
2. [File di configurazione ao-lrat.conf](#2-file-di-configurazione-ao-lratconf)
3. [Consultare e copiare i risultati](#3-consultare-e-copiare-i-risultati)
4. [Laboratorio: vedere tutte le categorie di rischio](#4-laboratorio-vedere-tutte-le-categorie-di-rischio)
5. [Test automatici ed esempi](#5-test-automatici-ed-esempi)
6. [Struttura del repository e funzionamento](#6-struttura-del-repository-e-funzionamento)
7. [Problemi comuni](#7-problemi-comuni)

---

## 1. Opzioni da riga di comando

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
| `--aggiorna` | Aggiorna la copia clonata all'ultima versione (`git pull`) |
| `--config FILE` | Usa un file di configurazione diverso da `ao-lrat.conf` |
| `--non-interattivo` | Nessuna domanda e nessun file di configurazione letto (automazioni; usato dallo script stesso sul server remoto) |
| `--versione`, `--help` | Versione e istruzioni |

---

## 2. File di configurazione ao-lrat.conf

La configurazione guidata salva le risposte in `ao-lrat.conf` (accanto allo script, permessi `600`,
escluso da git). Si può anche compilare a mano partendo dal modello `ao-lrat.conf.example`.
Il file viene letto in modo sicuro: solo righe `CHIAVE=valore` con chiavi note, nessun codice eseguito.
Le opzioni da riga di comando prevalgono sempre sul file.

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
| Usare una chiave SSH dedicata (solo lanciatore Windows) | `CHIAVE_SSH` | sì |

---

## 3. Consultare e copiare i risultati

### Sul computer analizzato

```bash
cd ~/AO-LRAT-<nome>-<data>
column -s';' -t < rischi.csv | less -S        # tabella dei rischi in colonne
grep -E ';(Critico|Alto);' rischi.csv         # solo rischi critici e alti
ls output-grezzi/                             # output originali degli strumenti
```

### Download dal browser

Il download dal browser avvia un piccolo server web temporaneo: ascolta solo sull'indirizzo di rete
della macchina, serve **solo** la cartella dei risultati, risponde solo al link con il **codice
casuale**, apre la porta nel firewall (ufw/firewalld) solo per quel tempo e si spegne premendo Invio
o comunque dopo **15 minuti**. Dalla pagina si scarica tutto in un unico ZIP o i singoli file.

### Cartella condivisa di VirtualBox

Sul server `sudo apt install virtualbox-guest-utils`; in VirtualBox: Impostazioni → Cartelle condivise →
nome `condivisa`, *Montaggio automatico*; poi `bash AO-LRAT.sh --output /media/sf_condivisa`.

### Copia con scp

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

Per salvare direttamente nella cartella Download di Windows: al posto del `.` finale scrivere
`"$HOME\Downloads"` (PowerShell) oppure `"%USERPROFILE%\Downloads"` (Prompt dei comandi).

---

## 4. Laboratorio: vedere tutte le categorie di rischio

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

## 5. Test automatici ed esempi

```bash
bash test/esegui-test.sh
```

I test simulano le distribuzioni (file `os-release` finti), i gestori pacchetti, gli strumenti di
sicurezza e SSH con piccoli programmi di prova che restituiscono output realistici. Girano in una
cartella temporanea, **senza root e senza modificare il sistema**, e verificano (49 prove):
rilevamento di 8 distribuzioni e rifiuto di quelle non supportate, EPEL, report Word/HTML/CSV validi,
**rischio = impatto × probabilità su ogni riga**, profili rapido e completo, report anonimo,
configurazione guidata (tutte le domande, risposte salvate, seconda esecuzione senza domande, domande a ogni avvio con `CHIEDI_SEMPRE`, controllo preliminare prima del profilo (anche sul server remoto) e mostrato una sola volta, ClamAV sconsigliato con poca memoria nel profilo rapido e sempre incluso nel completo, permessi 600), modalità remota con verifica
SHA-256, **blocco di uno script alterato**, pulizia del server, download dal browser (accesso senza
codice e tentativi di uscire dalla cartella rifiutati).

I test verificano la logica dello script; non sostituiscono la prova su macchine reali.

La cartella `esempi/` contiene un **report di esempio** (HTML, Word, CSV e output del terminale)
generato con gli stessi dati simulati: `bash test/esegui-test.sh --esempio esempi` lo rigenera.

---

## 6. Struttura del repository e funzionamento

```
AO-LRAT/
├── AO-LRAT.sh                  script unico (Bash + analisi in Python, solo libreria standard)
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

## 7. Problemi comuni

| Sintomo | Causa | Soluzione |
|---|---|---|
| Nei comandi incollati compaiono `^[[200~`, `^[[201~` o una `~` finale (es. `Opzione sconosciuta: --reinstalla~`) | *Bracketed paste*: il terminale invia segnali di inizio/fine incolla che la shell non interpreta | `bind 'set enable-bracketed-paste off'` (per sempre: `echo 'set enable-bracketed-paste off' >> ~/.inputrc`); incollare una riga alla volta e controllare la riga prima di Invio |
| Ctrl+V non incolla | Vecchio Prompt dei comandi di Windows | Clic destro per incollare, oppure Proprietà → Opzioni → *Usa CTRL+MAIUSC+C/V*; meglio usare **Windows Terminal** |
| Nella finestra di VirtualBox non si riesce a incollare | La console della VM non condivide gli appunti | Lavorare in SSH dal PC: `ssh <utente>@<indirizzo-server>` |
| `scp` risponde con `usage: scp …` | Manca la destinazione | Aggiungere ` .` (spazio e punto) alla fine |
| `scp: command not found`, oppure i file non arrivano sul PC | `scp` lanciato sul server invece che sul PC | `exit` dalla sessione SSH e rilanciare dal prompt di Windows |
| I file copiati "non sono sul Desktop" | Con OneDrive il Desktop visibile è `C:\Users\nome\OneDrive\Desktop` | Copiare in `%USERPROFILE%` e aprire con `explorer` (sezione 3) |
| `cd %USERPROFILE%` non funziona | In PowerShell la sintassi è diversa | `cd $env:USERPROFILE` |
| `Connection closed by <indirizzo> port 22` subito dopo aver scritto la password | La password è stata inserita dopo più di 2 minuti dalla richiesta: il server chiude la connessione (`LoginGraceTime`) | Riprovare inserendo subito la password; il lanciatore Windows si ferma prima della richiesta e riprova fino a 3 volte (i risultati restano sul server in `~/AO-LRAT-ultimo`) |
| `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!` | La VM è stata reinstallata con lo stesso IP e ha una nuova chiave SSH | Verificare che l'impronta sia quella del proprio server, poi `ssh-keygen -R <indirizzo-server>` |
| `Permission denied` con ssh/scp | Password errata (spesso per layout di tastiera diverso al momento della creazione) | Reimpostarla dalla console della VM: `sudo passwd utente` |
| `git clone` dà `fatal: could not create work tree dir 'AO-LRAT': No such file or directory` | La cartella `AO-LRAT` è stata cancellata mentre il terminale era al suo interno: la cartella corrente non esiste più | Tornare nella home con `cd ~` e ripetere `git clone` |
| L'output non corrisponde al README (es. compare `FASE 4`, manca `report.html`, non fa le domande) | Nella cartella c'è ancora una copia clonata con una versione precedente; `git clone` non l'ha sovrascritta | Ripartire da zero (README, sezione 3.5) e controllare con `bash AO-LRAT.sh --versione` |
| `bash AO-LRAT.sh` dà `syntax error near unexpected token` e il file inizia con `<!DOCTYPE html>` | È stata scaricata la pagina web di GitHub (es. `wget https://github.com/...`) invece dello script | Usare `git clone` (README) oppure l'indirizzo `raw.githubusercontent.com`; controllare con `head -1 AO-LRAT.sh` |
| `bad interpreter` o `$'\r': command not found` | Il file è passato da Windows con gli "a capo" CRLF | `sed -i 's/\r$//' AO-LRAT.sh` (non serve se scaricato da GitHub) |
| Lunga pausa alla prima esecuzione (baseline rkhunter, firme ClamAV) | Calcolo dell'impronta dei file di sistema e download di ~300 MB di firme, solo la prima volta | Attendere; dalle volte successive firme e database vengono riscaricati solo se più vecchi di un giorno |
| La VM si blocca con `rcu_preempt detected stalls on CPUs` | VirtualBox sopra Hyper-V (WSL2) con più vCPU | Impostare **1 vCPU**, oppure avviare Windows senza Hyper-V (`bcdedit /set hypervisorlaunchtype off`) |
| Lynis o ClamAV sembrano bloccati | Scansioni lunghe su VM lente | Ogni fase mostra `[n/8]`, il tempo trascorso e la durata tipica; il profilo rapido (predefinito) limita ClamAV alle cartelle a rischio, `--no-clamav` lo salta |
| Il link per scaricare il report non si apre dal PC | Il PC non è sulla stessa rete della macchina (es. solo NAT in VirtualBox) | Usare la scheda *solo host* oppure `scp` (sezione 3) |

---
