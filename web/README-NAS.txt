FOXTROT WEB 1.0.20 — AntorsLAB
Edizione browser per Synology, UGREEN e altri NAS Docker.
Stesso account Navidrome, stessa coda condivisa (come Foxtrot desktop).
Foxtrot non memorizza le credenziali: il gestore password del browser
può proporre il salvataggio dopo l’accesso. Foxtrot conserva solo preferenze grafiche
associate a un identificativo hash di server/account. Non è un server musicale.

INSTALLAZIONE (dopo aver creato il pacchetto sul Mac)
1. Estrai Foxtrot-1.0.20-Web-NAS.zip nella cartella Docker del NAS.
   Es. /volume1/docker/foxtrot-web. Mantieni i file dotfile (.env).
2. In Container Manager > Progetto > Crea, scegli la cartella estratta
   e il compose.yaml. In alternativa via SSH nella cartella:
     sudo docker compose up -d
   La prima volta Docker scarica nginx:stable-alpine.
3. Verifica che la porta 17890 TCP sia libera. Nel file .env:
   FOXTROT_BIND_IP=NAS-LAN-IP (sostituire con IP reale del NAS)
   FOXTROT_PORT=17890
   NAVIDROME_UPSTREAM=http://NAS-LAN-IP:4533 (sostituire con indirizzo reale raggiungibile dal container)
   Se Navidrome ascolta su un'altra porta INTERNA, correggila.
4. Solo dalla LAN fidata: http://NAS-LAN-IP:17890/
   Login Navidrome normale (nessun URL server da inserire).
   Non usare questa connessione HTTP fuori casa.
5. Se non funziona: sudo docker compose logs --tail=40 foxtrot-web
   Nessun servizio Navidrome viene arrestato o riconfigurato.

ACCESSO ESTERNO — DA CONFIGURARE DOPO IL COLLAUDO LAN
   Usa un reverse proxy HTTPS di DSM verso 127.0.0.1:17890 (se cambi
   FOXTROT_BIND_IP a 127.0.0.1) oppure NAS-LAN-IP:17890.
   Dominio/certificato: quello assegnato al nuovo endpoint Foxtrot.
   Scegli una porta HTTPS esterna libera, certificato valido e mapping TCP
   verso il proxy DSM; NON esporre 17890 direttamente sul router.
   Non cambiare le regole esistenti di Jellyfin o Navidrome.
   Sul nuovo proxy non registrare query string: Subsonic usa token nella URL.
   Una volta verificato HTTPS, preferire binding a 127.0.0.1.
   Se il firewall DSM è attivo, consentire solo ciò che è necessario.
   Il reverse proxy non deve riscrivere /rest/ né forzare buffering degli stream.

USO
   Accedi con lo stesso account utilizzato su Mac e PC. Coda e posizione
   condivise tramite Navidrome, checkpoint ogni 5 secondi quando possibile.
   Non si tratta di riproduzione sincronizzata simultanea. Chrome può
   rallentare i timer in background o bloccare l'autoplay: premi Play.
   Chiudere la scheda bruscamente può lasciare l'ultimo checkpoint salvato.
   Sul PC del lavoro usa HTTPS, finestra in incognito, Disconnetti e chiudi.
   Non salvare le password nel gestore del browser su computer condivisi.
   Rispetta le policy del luogo di lavoro.
   Le funzioni native (download con cartelle, modifica immagini artista/playlist)
   non sono incluse. I tasti multimediali precedente/successivo usano
   Media Session, quando disponibile.
   M4A/ALAC: il client richiede FLAC (lossless), poi MP3 fino a 320 kbps
   se il primo tentativo non si carica. Ulteriore tentativo originale.
   I file originali restano immutati. Navidrome deve consentire la
   transcodifica; il formato effettivo può dipendere dal server.
   Il salto nella traccia transcodificata usa timeOffset (secondi) quando
   Navidrome pubblicizza l’estensione transcodeOffset; altrimenti tenta
   il seek nativo del browser. Errori mostrano i formati provati e il codice audio.
   Non serve installare una PWA: è un'app web direttamente nel browser.
   Non è stato eseguito il collaudo Flutter nativo / Navidrome reale qui.

AGGIORNAMENTO
   Generare nuovo pacchetto e sostituire i file statici a container fermo,
   conservando il proprio .env; riavviare solo Foxtrot-Web.
