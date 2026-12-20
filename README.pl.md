<p align="center">
  <img src="docs/assets/banner.svg" alt="Scarlett16: warstwa zgodności Xbox Series dla Windows, dostrojona pod karty GTX 16, z programowym i sprzętowym ray tracingiem" width="100%">
</p>

<p align="center">
  <a href="LICENSE"><img alt="Licencja: GPL-3.0-or-later" src="https://img.shields.io/badge/licencja-GPL--3.0--or--later-7A2CF5?style=for-the-badge"></a>
  <img alt="Windows 10 / 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-B01FC4?style=for-the-badge&logo=windows&logoColor=white">
  <img alt="GPU: GTX 16 i RTX" src="https://img.shields.io/badge/GPU-GTX%2016%20%C2%B7%20RTX-F01F5A?style=for-the-badge&logo=nvidia&logoColor=white">
  <img alt="Polski i angielski" src="https://img.shields.io/badge/UI-PL%20%C2%B7%20EN-FF3B2F?style=for-the-badge">
  <a href="https://git.larpcity.xyz/larpcity/larp"><img alt="Na bazie LarpCity" src="https://img.shields.io/badge/na%20bazie-LarpCity-C070FF?style=for-the-badge&logo=forgejo&logoColor=white"></a>
</p>

<p align="center"><a href="README.md">English</a> &nbsp;·&nbsp; <b>Polski</b> &nbsp;|&nbsp; <a href="https://github.com/13flixzy12/Scarlett16">GitHub</a> &nbsp;·&nbsp; <a href="https://codeberg.org/13flixzy12/Scarlett16">Codeberg</a> &nbsp;·&nbsp; <a href="https://scarlett16.pages.dev/">Strona</a></p>

**Scarlett16** uruchamia wersję gry z Xbox Series natywnie na Windowsie, z Twojej własnej kopii. Rozwijany pod karty **NVIDIA GTX 16**: programowy ray tracing dla kart
bez rdzeni RT (karty RTX używają własnego, z DLSS), światło we wnętrzach bez RT, budżety streamingu pod 6 GB VRAM i kompilacja pipeline'ów, która mieści się
w 16 GB RAM. Grę odpalasz z pełnoekranowej aplikacji w terminalu, **po polsku albo po angielsku**, która przy okazji
wszystko konfiguruje: sprawdza pliki gry, ustawia profil konsoli, rozdzielczość, skalowanie i generowanie klatek
przed startem gry, pokazuje na żywo FPS i obciążenie karty w trakcie gry i sama się aktualizuje, nie ruszając
cache shaderów, ustawień ani zapisów.

> [!IMPORTANT]
> W tym repozytorium **nie ma plików, kodu ani zasobów gry**. Potrzebujesz własnej kopii. Projekt nie jest powiązany
> z twórcą ani wydawcą gry ani przez nich wspierany.

## Spis treści

- [Podgląd](#podgląd)
- [Co jest w Scarlett16](#co-jest-w-scarlett16)
- [Jak to działa](#jak-to-działa)
- [Pod karty GTX 16](#pod-karty-gtx-16)
- [Wymagania](#wymagania)
- [Wydajność](#wydajność)
- [Pierwsze kroki](#pierwsze-kroki)
- [Aplikacja w terminalu](#aplikacja-w-terminalu)
- [Opcje](#opcje)
- [Kody wyjścia i crashe](#kody-wyjścia-i-crashe)
- [Budowanie ze źródeł](#budowanie-ze-źródeł)
- [Wsparcie](#wsparcie)
- [Licencja i podziękowania](#licencja-i-podziękowania)

## Podgląd

<p align="center">
  <img src="docs/assets/screen-menu-pl.png" alt="Menu Scarlett16: karta statusu z folderem gry, kartą graficzną, VRAM, sterownikiem i RAM oraz opisem podświetlonej pozycji" width="100%">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/assets/screen-settings-pl.png" alt="Ustawienia gry: profil konsoli, rozdzielczość, skalowanie i jego tryb z rozmiarem renderu, generowanie klatek, limit klatek"></td>
    <td width="50%"><img src="docs/assets/screen-update-pl.png" alt="Dostępna aktualizacja przy starcie: teraz albo później"></td>
  </tr>
  <tr>
    <td align="center"><sub>Ustawienia gry przed startem, zapisywane tam, gdzie zapisuje F10</sub></td>
    <td align="center"><sub>Nowa wersja proponowana przy starcie; cache i ustawienia zostają</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/screen-setup-pl.png" alt="Pierwsza konfiguracja, krok 3 z 4: folder gry"></td>
    <td width="50%"><img src="docs/assets/screen-files-pl.png" alt="Sprawdzanie plików gry: każdy plik sprawdzony, dwa uszkodzone wskazane"></td>
  </tr>
  <tr>
    <td align="center"><sub>Pierwsza konfiguracja: języki, folder gry, ten komputer</sub></td>
    <td align="center"><sub>Sprawdzanie plików znajduje to, co zostawiło przerwane kopiowanie</sub></td>
  </tr>
</table>

## Co jest w Scarlett16

<p align="center"><img src="docs/assets/features-pl.svg" alt="Co jest w Scarlett16: programowy i sprzętowy ray tracing (tłumaczy się 2682 z 2682 programów compute; w shaderach na GTX 16, na rdzeniach RT karty RTX), światło we wnętrzach, 6 GB VRAM (budżet 1700 MB), 16 GB RAM (8 wątków kompilacji), sprawdzanie plików (208,6 GB w 5 s), aktualizacje bez strat, 11 ustawień gry, podgląd na żywo, English i Polski" width="100%"></p>

## Jak to działa

<p align="center"><img src="docs/assets/pipeline-pl.svg" alt="Twoje pliki gry, silnik larp, warstwa GTX 16, Windows i D3D12" width="100%"></p>

Silnik wczytuje plik wykonywalny gry, tłumaczy jej shadery na DXIL dla Direct3D 12 i odpowiada na wywołania,
które gra kieruje do bibliotek systemowych konsoli. Na karcie GTX 16 przebiegi ray tracingu liczą się w shaderach,
bo karta nie ma rdzeni RT.

## Pod karty GTX 16

<p align="center"><img src="docs/assets/gtx16-pl.svg" alt="Pod karty GTX 16: programowy ray tracing w shaderach (bez rdzeni RT), światło bez RT na siatce wokseli, odbicia bez czarnych płatów, budżet streamingu 1700 MB na kartach 6 GB, poprawka heapu shaderów NVIDIA (bez 0x887A0005), detale według FPS (15–19), 8 wątków kompilacji przy 16 GB RAM, mesh shadery w Shader Model 6.6, FSR „quality” z generowaniem klatek XeSS 2x" width="100%"></p>

## Wymagania

| | Minimum | Robione i testowane na |
|---|---|---|
| **Karta** | NVIDIA GTX 16xx albo dowolna RTX (mesh shadery, Shader Model 6.6) | GTX 1660 SUPER, 6 GB |
| **Sterownik** | aktualny sterownik NVIDIA | 610.88 |
| **Procesor** | x86-64 z AVX2 | AMD Ryzen 5 3600 (6 rdzeni, 12 wątków) |
| **Pamięć** | RAM + plik wymiany razem 32 GB (zalecane 40 GB) | 16 GB RAM (2 × 8 GB, 3200 MHz) + 25 GB pliku wymiany |
| **System** | Windows 10 lub 11, 64-bit | Windows 11 Home |
| **Gra** | własna kopia, build `b99f876b` pliku `game_scarlett_master.exe` | |

Karty GTX 10xx i starsze nie mają mesh shaderów i nie uruchomią gry (kod 78).

## Wydajność

<p align="center"><img src="docs/assets/performance-pl.svg" alt="Wydajność 0.5.0: mediana 15,3 FPS bez generowania klatek, najwolniejsze 10% 12,4, minimum 6,9, z 96 minut gry; rozkład 1148 pomiarów co 5 sekund; GTX 1660 SUPER, 1920×1080 z FSR „quality”" width="100%"></p>

Mierzone na komputerze z tabeli wyżej, z ustawieniami poniżej, chyba że wiersz mówi inaczej. Każde nowe wydanie
porównuję z poprzednim, na tym samym komputerze i z tymi samymi ustawieniami. Liczby to klatki, które gra renderuje
na sekundę, bez generowania klatek (ono podwaja to, co widać), ze średnich 5-sekundowych w `play.log`, w samym
świecie gry, bez menu i ekranów ładowania.

| Wersja | Mediana | Najwolniejsze 10% | Najniżej | Granie | Co zmieniło się w wydajności |
|---|---|---|---|---|---|
| 0.5.0 | 15,3 FPS | 12,4 FPS | 6,9 FPS | 96 min w świecie gry, jedna sesja prawie dwóch godzin; wolniej w drugiej godzinie, gdy pamięć karty przekracza budżet | późniejsze poprawki światła (uśrednione latarnie, lustra w każdej klatce) i wygląd paneli w grze; bez zmian w szybkości |
| 0.4.0 | 15,6 FPS | 13,7 FPS | 9,8 FPS | 3,5 min w świecie gry, pierwszy start wersji | nowe światło bez ray tracingu (liczone z klatki, siatka wokseli na jednym wątku CPU) |
| 0.2.1 | 18,4 FPS | 15,2 FPS | 11,8 FPS | 75 min w mieście, w dzień i w nocy; FSR „performance” (renderowanie 960×544) | działają cienie od lamp (5 programów więcej) |

Ustawienia: profil Series S, wyjście 1920×1080, AMD FSR „quality” (renderowanie 1280×720), generowanie klatek
XeSS 2x, limit 60 klatek, niskie ustawienia jakości, programowy ray tracing. Od 0.4.0 mierzę na FSR „quality”;
0.2.1 było mierzone na FSR „performance”, więc jego wiersza nie da się porównać z kolejnymi.

Wcześniejszych wersji nie mierzyłem w ten sposób: ich sesje były w innych miejscach, więc ich liczb nie da się
porównać.

## Pierwsze kroki

1. Pobierz wydanie z [Releases](https://github.com/13flixzy12/Scarlett16/releases) (albo [zbuduj paczkę sam](#budowanie-ze-źródeł))
   i rozpakuj je do własnego folderu, poza folderem gry.
2. Uruchom **`scarlett16.cmd`**. Za pierwszym razem otworzy się konfiguracja:
   1. język aplikacji (Polski albo English),
   2. język gry (`pl-PL`, `en-US` albo ten z Windows),
   3. folder gry; jego archiwa `.rpf` są od razu sprawdzane,
   4. ten komputer: karta, VRAM, sterownik, RAM i plik wymiany oraz poprawka heapu shaderów NVIDIA dla kart 6–10 GB.
3. Wybierz **Graj**. Pierwszy start raz skompiluje pipeline'y pod Twoją kartę: licznik jest u góry okna gry,
   a sterowanie czeka, aż kompilacja się skończy.

`configure.cmd` otwiera konfigurację od nowa. `scarlett16.cmd -Play` pomija menu, a `-Intro` zostawia intro.
Trybu lekkiego z 0.1.0 już nie ma (patrz changelog); `-Light` uruchamia grę normalnie.

<p align="center"><img src="docs/assets/update-pl.svg" alt="Aktualizacje: nowa wersja proponowana przy starcie, sprawdzone SHA-256, podmienione pliki programu; cache, data, logi, options.ini i game-dir.txt zostają" width="100%"></p>

**Aktualizacja.** Wybierz w menu **Aktualizacja**: aplikacja sprawdzi na GitHubie najnowsze wydanie, pobierze je,
sprawdzi SHA-256 i podmieni tylko pliki programu. Gdy jest nowa wersja, przy starcie wyskoczy okno z pytaniem,
czy aktualizować teraz, czy później. Cache shaderów, ustawienia, zapisy, logi i folder gry zostają, więc
nic nie kompiluje się od nowa i niczego nie trzeba ustawiać ponownie. Możesz też rozpakować nowy zip na stary folder:
od 0.2.0 zip nie zawiera żadnych Twoich plików (`options.ini` i presety F10 są w `defaults\` i trafiają na miejsce
tylko wtedy, gdy ich nie masz). Do ręcznej aktualizacji każde wydanie ma też mały `Scarlett16-update-win64.zip`: sam
program, bez bibliotek, które już masz; skopiuj zawartość jego folderu `Scarlett16` na swój. Z wersji 0.1.0, która nie
ma Aktualizacji, zrób tak jeden raz.

<p align="center"><img src="docs/assets/versioning-pl.svg" alt="Numery wersji: 0.X.0 to coś nowego (i każda kompilacja shaderów od nowa), 0.X.Y poprawki i ulepszenia, 0.X.Y-test.N wydanie testowe, którego Aktualizacja nie proponuje; wydanie testowe jest przetestowane i zmierzone przed wydaniem; wersja jest w menu, w panelu F9 i w logu" width="100%"></p>

**Wydania testowe.** Wersja taka jak `0.3.0-test.1` to wydanie testowe: na stronie Releases ma znacznik
*Pre-release* i Aktualizacja nigdy go nie proponuje. Pobierz je ręcznie, żeby wypróbować to, co nadchodzi; gdy
wyjdzie `0.3.0`, Aktualizacja je zaproponuje. Wersję, której używasz, widać w rogu menu, w panelu F9 i na początku
każdego logu. Jak dobieramy numery: [docs/releasing.md](docs/releasing.md).

## Aplikacja w terminalu

| Menu | Co robi |
|---|---|
| **Graj** | Uruchamia grę: na GTX 16 z programowym ray tracingiem (poprawny obraz, bez czarno-białych plam), na RTX ze sprzętowym ray tracingiem i DLSS. |
| **Ustawienia gry** | Profil konsoli (Series S albo X), rozdzielczość, skalowanie obrazu i jego tryb, generowanie klatek i generator, limit klatek, wyostrzanie, ulepszenia tekstur na klatkę, rozmycie ruchu i okno, jeszcze przed startem gry. Trafiają do `settings.ini` gry, tego samego, który zapisuje F10 (konsola i limit klatek do `options.ini`). |
| **Ustawienia** | Język aplikacji i gry, budżet streamingu i wątki kompilacji, zapisywane od razu. |
| **Aktualizacja** | Sprawdza na GitHubie, czy jest nowsza wersja, i instaluje ją po sprawdzeniu SHA-256; cache shaderów, ustawienia, zapisy, logi i folder gry zostają. |
| **Sprawdź pliki gry** | Sprawdza początek każdego `.rpf` i próbkuje każdy plik gry (także strumienie `data\ttdb`) w poszukiwaniu zer, które zostawia przerwane kopiowanie: sekundy na SSD (`larp check-archives <folder> --deep`). |
| **Narzędzia** | Poprawka heapu NVIDIA, czyszczenie cache shaderów sterownika (potrafi mieć 50+ GB), Intel XeSS 3.0.2, logi, `options.ini`. |
| **Konfiguracja** | Cztery kroki konfiguracji od nowa. |

Aplikacja wypełnia całe okno i dopasowuje się do jego rozmiaru. Rysuje w 24-bitowym kolorze, w gradiencie
od niebieskiego do zachodu słońca, a na dole menu pokazuje ostatnie uruchomienie (godzinę, tryb i wynik). Log każdego
uruchomienia ląduje w `logs\old\`. Konsola bez obsługi sekwencji VT dostaje zwykły tekst i numerowane odpowiedzi.

## Opcje

Wszystko jest w pliku `options.ini` obok `scarlett16.cmd`; menu Ustawienia zapisuje ten sam plik.

| Klucz | Wartości | Domyślnie |
|---|---|---|
| `launcher_language` | `en`, `pl`, `auto` (jak Windows) | `en` |
| `game_language` | `en-US`, `pl-PL`, …, `system` | `en-US` |
| `frame_rate` | `20`, `30`, `40`, `60` | `60` |
| `console` | `series-s` (sprawdzona na kartach 6 GB), `series-x` (więcej pamięci dla gry) | `series-s` |
| `stream_budget` | `auto` (1700 MB na kartach do 6 GB), `default` albo MB | `auto` |
| `pipeline_workers` | `auto` (8 przy 16 GB RAM, 12 przy większej) albo liczba | `auto` |
| `check_updates` | `yes`: przy każdym starcie pytaj w tle GitHuba o nowszą wersję i proponuj ją (sama niczego nie pobiera); `no` | `yes` |
| `ray_tracing` | `auto`: sprzętowy ray tracing na karcie RTX, programowy (z poprawkami światła) na GTX 16; `hardware`; `software`. Przy sprzętowym pierwszy start zapisuje ustawienia gry pod RTX (DLSS Quality, generowanie klatek DLSS 2x; na RTX 20/30 przez MFG Unlocker, który aplikacja pobiera sama) w miejsce domyślnych, jeśli nie były zmieniane | `auto` |
| `own_window` | `yes`: własny profil Windows Terminal (bez marginesu i paska przewijania); `no`: zostaje w oknie, z którego startuje | `yes` |
| `LARP_...` | Zmienna silnika do testów, po jednej w linii (`LARP_ALIAS_SHARE = 0`), ważniejsza od wartości aplikacji. Ustawiona w konsoli nie dochodzi do gry. Ekran gry i zapisany log je wymieniają. | brak |

Najważniejsze ustawienia obrazu są też w **Ustawieniach gry**; wszystkie, razem z detalami, są w menu gry pod **F10**.

## Kody wyjścia i crashe

| Kod | Znaczenie | Co zrobić |
|---|---|---|
| `0` | Gra zamknęła się normalnie. | |
| `79` | Archiwum `.rpf` jest wyzerowane, ucięte albo nieczytelne; gra nie wystartowała. | Skopiuj wskazane archiwum jeszcze raz ze swojego źródła. |
| `78` | Karta nie ma mesh shaderów albo SM 6.6. | Potrzebna karta GTX 16xx albo RTX. |
| `-2147483645` `0x80000003` | Gra zatrzymała się na asercie. Offset w `data\7952987A\crashes.log` mówi dlaczego. | Zobacz [przewodnik po crashach](docs/troubleshooting-and-crashes.md#3-diagnosing-exit--2147483645-0x80000003-by-exact-crash-offset) (po angielsku). |
| `-2005270523` `0x887A0005` | Utrata urządzenia GPU. | Narzędzia → poprawka heapu NVIDIA. |

Po każdym uruchomieniu aplikacja tłumaczy kod, który dostała, a przy asercie także offset crasha.

## Budowanie ze źródeł

Potrzebujesz Rusta (wersja jest przypięta w `rust-toolchain.toml`), Visual Studio Build Tools z pakietem C++ x64
i Windows SDK; jego `dxc.exe` kompiluje shadery zastępcze (inny wskażesz zmienną `DXC`).

```powershell
.\scripts\check.ps1                 # cargo check, testy i składnia skryptów paczki
.\scripts\build-package.ps1 -Dev    # szybka paczka debug w target\package\Scarlett16
.\scripts\build-package.ps1 -Zip    # paczka release (x86-64-v3, fat LTO), jej zip i SHA-256
```

`build-package.ps1` pobiera D3D12, DLSS, FSR, XeSS, Streamline, MFG i SDL3 od ich wydawców przez
`scripts\get-runtimes.ps1` i sprawdza każdy plik z przypiętym SHA-256; `-SkipRuntimes` je pomija.

Zgłoszenia błędów: dołącz `logs\old\play-*.log` i `data\7952987A\crashes.log`, nigdy plików gry ani zapisów.
Jak pomóc: [CONTRIBUTING.md](CONTRIBUTING.md); zasady dla kontrybutorów są w [AGENTS.md](AGENTS.md), sprawy
bezpieczeństwa w [SECURITY.md](SECURITY.md).

## Wsparcie

Scarlett16 powstaje po godzinach. Jeśli uruchamia Twoją grę, możesz [postawić mi kawę](https://buymeacoffee.com/13flixzy12).

## Licencja i podziękowania

Scarlett16 jest na licencji [GNU GPL v3.0 lub nowszej](LICENSE). Stoi na pracy projektów wymienionych w
[NOTICE](NOTICE), przede wszystkim [LarpCity](https://git.larpcity.xyz/larpcity/larp) i jego kontrybutorów, oraz osób
widocznych w historii gita. Biblioteki zewnętrzne mają własne licencje.

<p align="center"><img src="docs/assets/logo.svg" alt="Scarlett16" width="420"></p>
