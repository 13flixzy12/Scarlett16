Scarlett16
=========

EN
--
Scarlett16 runs the Xbox Series version of the game on Windows from your own copy. No game files are included.
Made for NVIDIA GTX 16 / RTX cards (tested on a GTX 1660 SUPER 6 GB, Ryzen 5 3600, 16 GB RAM).

1. Extract this folder somewhere of your own (not inside the game's folder, not from inside an archive viewer).
2. Run scarlett16.cmd. The first start opens the setup: language, game language, the game's folder
   (its .rpf archives are checked) and this PC, with the NVIDIA shader heap fix for 6-10 GB cards.
3. Pick Play in the menu. The first start compiles the pipelines for your card (once).
   scarlett16.cmd -Play skips the menu.
   configure.cmd opens the setup again; fix-nvidia-crash-ADMIN.cmd is the NVIDIA fix on its own.
4. Updates: Update in the menu downloads the newest version and keeps your shader cache, settings, saves and logs.
   A new zip extracted over this folder keeps them too: none of your files are in it.

options.ini: language of these messages (launcher_language = en / pl), game language (game_language = en-US / pl-PL),
frame rate, console profile, streaming budget and compile workers. Game settings in the menu sets the console,
resolution, upscaler, frame generation and frame rate cap before the game starts; the rest is in the game's F10 menu.
Logs: logs\old\play-*.log, one per run, and data\7952987A\crashes.log. Attach both when you report a problem:
https://github.com/13flixzy12/Scarlett16/issues

Exit code 79: a game archive (.rpf) is damaged, usually by an interrupted copy. The log names it; copy it again.
Tools menu: NVIDIA fix, clearing the driver's shader cache (it can pass 50 GB), Intel XeSS 3.0.2, the logs folder.

PL
--
Scarlett16 uruchamia wersję gry z Xbox Series na Windowsie z Twojej własnej kopii. Paczka nie zawiera plików gry.
Robione pod karty NVIDIA GTX 16 / RTX (testowane na GTX 1660 SUPER 6 GB, Ryzen 5 3600, 16 GB RAM).

1. Rozpakuj ten folder w swoje miejsce (nie do folderu gry i nie uruchamiaj z wnętrza archiwum).
2. Uruchom scarlett16.cmd. Pierwszy start otwiera konfigurację: język, język gry, folder gry
   (sprawdza archiwa .rpf) i ten komputer, z poprawką heapu shaderów NVIDIA dla kart 6-10 GB.
3. Wybierz w menu Graj. Pierwszy start kompiluje pipeline'y pod Twoją kartę (raz).
   scarlett16.cmd -Play pomija menu.
   configure.cmd otwiera konfigurację od nowa; fix-nvidia-crash-ADMIN.cmd to sama poprawka NVIDIA.
4. Aktualizacje: Aktualizacja w menu pobiera najnowszą wersję i zostawia cache shaderów, ustawienia, zapisy i logi.
   Nowy zip rozpakowany na ten folder też je zostawia: nie ma w nim żadnych Twoich plików.

Język komunikatów i gry zmienisz w menu Ustawienia (albo w options.ini: launcher_language, game_language).
Ustawienia gry w menu: profil konsoli, rozdzielczość, skalowanie, generowanie i limit klatek przed startem gry;
reszta jest w menu gry pod F10.
Logi: logs\old\play-*.log (po jednym na uruchomienie) i data\7952987A\crashes.log. Dołącz oba do zgłoszenia:
https://github.com/13flixzy12/Scarlett16/issues

Kod wyjścia 79: uszkodzone archiwum gry (.rpf), zwykle przez przerwane kopiowanie. Log je wymienia; skopiuj je ponownie.
Menu Narzędzia: poprawka NVIDIA, czyszczenie cache shaderów sterownika (potrafi mieć 50+ GB), Intel XeSS 3.0.2, folder z logami.

GPL-3.0-or-later: LICENSE.txt, NOTICE.txt. Source / źródła: https://github.com/13flixzy12/Scarlett16
