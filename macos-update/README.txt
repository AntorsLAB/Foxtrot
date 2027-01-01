FOXTROT — AntorsLAB — 1.0.20 (build 34) — macOS
Aggiornamento dalla 1.0.9, 1.0.10, 1.0.11, 1.0.12 o 1.0.13 (anche Fix 1) o 1.0.14 o 1.0.15 o 1.0.16.
NOVITÀ 1.0.20
- Memorizza la modalità Home per account, prima di caricare gli album.
- Canale release GitHub AntorsLAB/Foxtrot.

NOVITÀ 1.0.16 (build 30)
- Unica coda condivisa sul server Navidrome per account. Nessun ripristino
  della precedente sessione locale 1.0.15.
- Ordine della coda, brano corrente e posizione in millisecondi.
  Ripristino in pausa; premi Play per riprendere sul nuovo dispositivo.
- Checkpoint ogni 5 secondi, ai cambi di stato e alla chiusura quando possibile.
- Lettura prima di scrivere e verifica successiva: conflitti gestiti al meglio
  delle API, che non offrono un blocco atomico tra client.
- Compatibilità API per indice quando disponibile; API legacy per ID.
  Duplicati correnti non distinguibili dalla API legacy.
- Volume e modalità di riproduzione non sincronizzati; provenienza della
  playlist non contenuta nella API. Brano fuori coda non trasferibile.
- Usare lo stesso server e account su entrambi i dispositivi. Nessun servizio
  aggiuntivo sul NAS. In caso di connessione persa, ultimo checkpoint salvato.
- Compilazione e prova sulla vera installazione Navidrome da effettuare.

NOVITÀ 1.0.14 (build 28)
- Play sulla copertina selezionata: carica tutti gli album selezionati,
  quello cliccato per primo. Casuale mescola tutti i loro brani.
- Dimensione unica persistente per griglie (artisti, album, playlist e generi).
  Copertine quadrate, numero colonne adattivo.
- Tabelle: checkbox e cuori fissi, colonne adattive, barra orizzontale
  quando necessario; punti rimossi dalle righe e dalle copertine.
  Menu contestuale mantenuto col tasto destro.
- Volume numerico 0–100%, tasti +/- 1%, slider.
- Scarica… nel menu contestuale di brani e album, inclusa selezione multipla.
  Cartella scelta dall'utente, struttura Artista Album/(Anno) Album/
  Disco-Traccia - Titolo.estensione. Anno assente omesso, traccia ignota 00.
  Nessuna sovrascrittura, controllo dimensione originale, annullamento.
  Servono permessi di download su Navidrome. Non modifica il NAS.
  Se il server transcodifica i download, disabilitare AutoTranscodeDownload
  nella configurazione di Navidrome; il client rifiuta dimensioni non conformi.
- macOS: solo accesso scrittura alle cartelle scelte dall'utente.
- Test di compilazione e di esecuzione sui sistemi reali da effettuare.

NOVITÀ 1.0.13
- Fix 1: rimossa la costante dalla mappa delle dimensioni delle copertine.
- Menu dimensione copertine nella griglia: piccole, medie, grandi, molto
  grandi; preferenze separate per artisti e album, salvate localmente.
- Copertine da 36 px nella coda.
- Clic primario fuori dai checkbox della coda annulla la selezione.
  Comandi di selezione multipla e menu contestuale restano utilizzabili.
- Rimozione del brano corrente o svuotamento coda non toccano playback,
  posizione, metadati o contatore. Se possibile, alla fine del brano
  corrente si continua dal successivo superstite, altrimenti si ferma.

NOVITÀ 1.0.12
- Menu Rimuovi dalle playlist… su brani, coda e barra di riproduzione.
- Ricerca su richiesta nelle playlist modificabili di proprietà dell'utente.
- Selezione singola/multipla, origine preselezionata quando non ambigua.
- Rimozione di tutte le occorrenze nei soli elenchi spuntati, con controllo
  degli indici prima della scrittura e della lista residua dopo la scrittura.
- Coda, riproduzione e file musicali invariati; nessuna cancellazione NAS.
- Mantiene le novità 1.0.11 (volume esteso,
  menu contestuale player). Su Windows include fix guardia salti 200 ms.


Estrarre in Download, chiudere Foxtrot:
  bash "$HOME/Downloads/foxtrot-1.0.20-update/install.sh"
L'installer verifica la sorgente esatta della 1.0.9, 1.0.10, 1.0.11, 1.0.12 o 1.0.13 (anche Fix 1) o 1.0.14, crea un backup e
ripristina la versione precedente in caso di errori di analisi.
Collaudo:
  cd "$HOME/Developer/foxtrot"
  flutter run -d macos --release
DMG:
  bash "$HOME/Downloads/foxtrot-1.0.20-update/build-macos.sh"
Per la futura distribuzione GitHub, configurare FOXTROT_RELEASE_REPO
prima della build. Il controllo segnala le nuove release e apre la loro
pagina; non installa automaticamente. Build locale non notarizzata.
Test reali di riproduzione e modifica playlist ancora da eseguire.

DONAZIONI
Per le build ufficiali impostare FOXTROT_DONATION_EMAIL nell’ambiente prima della compilazione. In assenza di valore il pulsante PayPal non viene mostrato.
