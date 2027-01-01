FOXTROT WEB 1.0.19 — AntorsLAB
Sorgente per creare il pacchetto NAS sul Mac senza toccare Foxtrot macOS.
Richiede Flutter 3.50 / Dart 3.14 (come Foxtrot desktop), accesso Internet
per scaricare dipendenze/engine e spazio disco per la compilazione.

1. Estrai questo ZIP in Downloads.
2. Terminale:
   bash "$HOME/Downloads/foxtrot-1.0.19-web-source/build-web.sh"
3. Il file Foxtrot-1.0.19-Web-NAS.zip verrà creato sulla Scrivania soltanto
   se analisi, test e build Flutter terminano con successo.
4. Estrai lo ZIP risultante nel NAS e segui README-NAS.txt.
   Non occorre Flutter sul NAS. Non modificare la versione Mac né PC.
   L'interfaccia Web gira nel browser, i file musicali restano su Navidrome.

AGGIORNAMENTO DAL WEB 1.0.18
Dopo avere compilato il nuovo ZIP NAS, arresta soltanto Foxtrot-Web in
Container Manager. Rinomina la vecchia cartella site in site-backup-1.0.18
nella cartella del progetto già installato, quindi copia la nuova cartella
site dallo ZIP 1.0.19 nella stessa posizione. Mantieni compose.yaml e .env
esistenti. Avvia il container e ricarica Chrome (Cmd+Shift+R su macOS).
Per ripristinare: ferma il container e rimetti la precedente cartella site.
Non occorre modificare Navidrome, Mac, Windows, router o reverse proxy.

DONAZIONI
Per le build ufficiali impostare FOXTROT_DONATION_EMAIL nell’ambiente prima della compilazione. In assenza di valore il pulsante PayPal non viene mostrato.
