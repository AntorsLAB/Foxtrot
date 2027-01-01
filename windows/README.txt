FOXTROT — Simple Navidrome Player — AntorsLAB
1.0.19+33 / Windows x64 — PACCHETTO SORGENTE

Stessa base applicativa della 1.0.19 macOS, con adattatori Windows per
audio, tasti multimediali, credenziali e memoria. Nessuna modifica al Mac.

NOVITÀ 1.0.19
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


NOVITÀ RISPETTO ALLA 0.1.8
- Contatore riproduzioni Navidrome, barra di avanzamento classica (nessuna
  forma d'onda, nessun FFmpeg richiesto).
- Tabelle uniformi, copertine dei brani, disco/traccia, anno e genere.
- Selezioni multiple con checkbox; clic su un brano fuori dal checkbox
  riproduce solo il brano senza modificare la coda, salvo azioni esplicite.
- Anteprima album selezionati in griglia, menu contestuali, preferiti in coda;
  sostituzione della coda e rimozione anche del brano corrente.
- Pannelli e colonne ridimensionabili, preferenze grafiche persistenti.
- Navigazione indietro alla vista precedente; playlist e selezioni multiple.
- Donazioni PayPal facoltative e controllo aggiornamenti predisposto.

COMPILAZIONE (Windows 10/11 x64 Intel/AMD)
Richiede Flutter >= 3.50 / Dart >= 3.14, Visual Studio con sviluppo desktop
C++, Rust stable MSVC x64, Modalità sviluppatore Windows (symlink).
Inno Setup 6.3+ facoltativo per l'installer. Su un PC già usato per la
compilazione precedente non occorre reinstallare questi strumenti.

1. Estrai l'archivio in una cartella scrivibile, ad esempio Download.
2. Avvia Compila-Foxtrot.cmd con doppio clic, oppure da PowerShell:
     .\Compila-Foxtrot.cmd
3. Attendi analisi, test e build Release. Lo script crea una cartella
   build-project nuova e non sovrascrive progetti o dist preesistenti.
4. Nella cartella dist trovi:
     Foxtrot-1.0.19-Windows-x64-Setup.exe (se Inno Setup disponibile)
     Foxtrot-1.0.19-Windows-x64.zip
     Foxtrot-1.0.19-Windows-x64\foxtrot.exe (cartella portable completa)
   L'installer propone Programmi\AntorsLAB\Foxtrot e richiede elevazione
   solo durante l'installazione. L'AppId resta AntorsLAB.Foxtrot.
   Se una vecchia installazione è ancora in AppData, disinstallala prima.
   Non ripulire manualmente i dati dell'app se vuoi conservare le preferenze.
   Per provare il portable, estrai lo ZIP e conserva DLL e data con l'EXE.
   I destinatari non devono installare Flutter, Rust o Visual Studio.
   Su altri PC può servire Visual C++ Redistributable x64.
   L'installer non è firmato digitalmente.

Per ripetere una compilazione senza sovrascrivere niente:
  .\Compila-Foxtrot.cmd -ProjectDirectory .\build-project-2 -OutputDirectory .\dist-2
Per creare solo il portable:
  .\Compila-Foxtrot.cmd -SkipInstaller
Il bypass delle policy PowerShell vale soltanto per il processo dello script.

AUDIO E PREFERENZE
Audio WinRT (just_audio_windows 0.2.4), uscita audio di sistema.
Credenziali cifrate mediante flutter_secure_storage; preferenze e
dimensione normale della finestra conservate separatamente.
Tasti multimediali SMTC con titolo, artista, album, durata/posizione,
Play/Pausa, Stop, avanti/indietro e salti da 15 secondi quando Windows
inoltra i comandi alla sessione Foxtrot. Seek diretto dal pannello di
sistema e copertina di sistema non implementati. In caso di errore SMTC
restano disponibili i comandi interni.
La cache immagini si adatta alla RAM disponibile.
Preferiti, playlist e scrobbling usano il server Navidrome; login e
preferenze grafiche restano locali al PC.

AGGIORNAMENTI
In questa build il controllo aggiornamenti non è collegato a GitHub.
Quando il repository pubblico sarà scelto, impostare nel processo:
  $env:FOXTROT_RELEASE_REPO = 'owner/repository'
  .\Compila-Foxtrot.cmd
Il controllo richiede release stabili e asset con il nome previsto;
l'installazione rimane manuale. Non sono incluse credenziali del NAS.

COLLAUDO PRIMA DELLA DISTRIBUZIONE
- Login HTTPS e LAN, memorizzazione login, riavvio.
- Riproduzione M4A, FLAC e MP3; seek; fine traccia singola e da coda.
- Coda, sostituzione, eliminazione corrente, preferiti e playlist.
- Selezioni multiple, anteprima album, navigazione indietro, dimensioni
  delle colonne e pannelli dopo riavvio.
- Tasti multimediali di Windows e ottimizzazione cache.
- Installer/portable su un secondo PC senza strumenti di sviluppo.

STATO
Sorgenti e archivio controllati staticamente; nessun EXE precompilato.
Analisi Dart, test automatici e build effettiva vengono eseguiti sul PC.
La 1.0.16 macOS non viene modificata da questo pacchetto.

DONAZIONI
Per le build ufficiali impostare FOXTROT_DONATION_EMAIL nell’ambiente prima della compilazione. In assenza di valore il pulsante PayPal non viene mostrato.
