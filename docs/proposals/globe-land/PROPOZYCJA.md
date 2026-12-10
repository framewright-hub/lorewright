# Globe: składanie kuli z kształtów krain zamiast całych map

Stan: research i prototyp, 2026-12-10. Kod aplikacji nie został zmieniony.

## 1. Diagnoza (potwierdzona w kodzie)

- `Globe.patches` (`Sources/LorewrightCore/Globe.swift:160`) zamienia każdą mapę Cartographera w siatkę 24×24 na sferze, liczoną z **całego prostokąta obrazu** (od piksela 0,0 do width,height).
- `GlobeSCNView.rebuildSurface` (`Sources/Lorewright/GlobeView.swift:298`) kładzie na tę siatkę obraz mapy jako nieprzezroczysty `diffuse`, bez maski i bez kanału alfa.
- Mapa świata 2:1 (`Globe.isWholePlanet`, `Globe.swift:39`) staje się teksturą całej planety razem z ramką, kartuszem „The Known World”, różą wiatrów, belką skali i pergaminowym „morzem”.
- Skutek: na kuli leżą jeden na drugim prostokąty Tharn, Morvane, Skarngard i ponad 50 map miast (1200×1200 z kartuszem i różą), każdy z ramką. To jest dokładnie to, co widać na zrzutach.

## 2. Co mamy w danych

- Obrazy map są wgrywane przez użytkownika. W repozytorium nie ma generatora, z którego dałoby się wyeksportować czystą warstwę lądu.
- Mapy mają wektorowe regiony (`layers` → `region`), ale są zgrubne: Morvane ma 18 punktów, Tharn 25. Na mapie Morvane suma regionów obejmuje morze na południu (historyczne imperium Valmyr) i gubi zachodni brzeg. **Same wektory nie nadają się na maskę.** Nadają się jako ziarno: wskazują, gdzie na pewno jest wnętrze krainy.
- Świat „Blood Legacy” ma ten sam układ: 62 mapy, mapa świata 4096×2048, Tharn i Ymar pod nią, potem państwa, potem miasta.

## 3. Rozważone podejścia

| Podejście | Czystość (bez ozdób) | Wierność linii brzegowej | Koszt | Werdykt |
|---|---|---|---|---|
| A. Kula rysowana tylko z wektorów (rozbudowa istniejącego `ocean(land:)`) | pełna | słaba, wielokąty 7 do 25 punktów | mały | zostaje jako tryb zapasowy |
| B. Maska z wektorów nałożona na obraz | dobra | słaba, tnie brzeg i łapie morze | mały | odrzucone (sprawdzone w prototypie v1) |
| C. Maska z obrazu: ziarno z regionu, model koloru lądu i morza, kontur brzegu jako bariera, odrzucenie części niepołączonych z lądem, Vision na kartusze | dobra | dobra, idzie po narysowanym brzegu | średni | **rekomendowane** |
| D. Tylko ręczne malowanie maski | pełna | zależy od cierpliwości | dla użytkownika duży | jako korekta do C |
| E. Model AI (vision) wskazujący ozdoby | dobra | nie dotyczy | płatne API, prywatność | nie teraz |

## 4. Rekomendacja

Każda wersja mapy dostaje **maskę lądu** (obraz w odcieniach szarości tej samej wielkości co mapa). Globe rysuje z mapy tylko to, co pod maską. Wszystko poza lądem (ramka, kartusz, róża wiatrów, belka skali, tło pergaminu) znika, a morze daje sama planeta.

### 4.1 Wyliczenie maski (nowy plik `LorewrightCore/LandMask.swift`, CoreGraphics + Vision, bez zależności)

1. Ziarno: region własnego miejsca mapy (`map.place`), tylko obecny (bez `until`), mocno zwężony. Dla mapy bez miejsca: kontynenty. Gdy nie ma regionu: piny miejsc z mapy.
2. Model koloru lądu: k-means pikseli ziarna. Model morza: k-means pasa przy krawędzi mapy (tuż wewnątrz ramki), poza poszerzonym regionem. Kolory lądu bliskie morzu są odrzucane.
3. „Atrament”: piksele wyraźnie ciemniejsze od otoczenia (kontur brzegu, linie ramki, obramowania kartuszy). Są barierą.
4. Zalewanie od ziarna po pikselach bliższych lądowi niż morzu, bez przechodzenia przez atrament.
5. Domknięcie: kontur brzegu wraca do lądu, małe dziury (drzewa, miasta, napisy) są wypełniane, duże dziury w kolorze pergaminu nie. Zostają tylko części połączone z ziarnem, więc oderwane ozdoby same odpadają.
6. Odjęcie ozdób przez Vision: prostokąt z `VNDetectRectanglesRequest` jest odejmowany tylko wtedy, gdy zawiera napis z `VNRecognizeTextRequest` równy nazwie mapy lub z listy „scale”, „miles”, „legend”, „key”. Na Morvane i Tharn to wykrywa oba kartusze i obie belki skali, a pomija fałszywe prostokąty.
7. Krawędź maski wygładzona o 2 do 3 px, żeby szwy między mapami nie były ostre.

### 4.2 Zapis

- `MapVersion` dostaje `landMask: String?` (np. `maps/map-morvane/v1-Morvane.mask.png`) i `landMaskSource: "auto" | "edited"`. Maska należy do wersji: nowa wersja obrazu liczy nową maskę, ręcznie poprawiona nie jest nadpisywana.
- Plik leży w świecie, więc trafia do kopii zapasowych i do `lw-check` (SHA jak obraz mapy).
- Liczenie w tle przy dodaniu wersji mapy i jednorazowo dla istniejących map przy pierwszym otwarciu Globu.

### 4.3 Cartographer: podgląd i korekta

- Przełącznik „Ląd dla Globu”: nakładka pokazuje, co pójdzie na kulę.
- Pędzel „dodaj ląd” i „usuń”, narzędzie „usuń ozdobę” (zaznaczenie prostokąta), „Przelicz automatycznie”.
- Mapy miast 1200×1200 to prawie w całości ląd: maska = cała mapa minus ozdoby i ramka.

### 4.4 Globe: składanie

- Planeta zawsze ma własne morze (gradient, lód na biegunach, jak dziś w `ocean(land:)`). Mapa świata 2:1 też przechodzi przez maskę, więc pergaminowe tło nie udaje oceanu.
- Każda łata dostaje obraz RGBA z maską w kanale alfa (najprościej: maska wypalona raz w alfę i zapisana w Caches; alternatywa `SCNMaterial.transparent`). Kolejność jak dziś: dziecko nad rodzicem (`depth`).
- Maska dziecka jest przycinana maską rodzica w miejscu, gdzie dziecko leży. Mapa portu nie zamaluje wtedy morza rodzica.
- Poziom szczegółu: mapa, która na ekranie ma mniej niż ok. 64 px, jest ukryta i pojawia się płynnie przy zbliżeniu. Dziś mapy miast są na kuli plamkami po kilkanaście pikseli.
- Mapa bez maski i bez regionu nie trafia na kulę (zamiast prostokąta z ramką). Panel Globu pokazuje ich listę z odnośnikiem do Cartographera.

## 5. Wyniki prototypu

Prototyp: `landmask-prototype.swift` i `vision-decorations-prototype.swift` w tym folderze (Swift, CoreGraphics, Vision; ten sam stos co aplikacja). Obrazy przed i po: `before-*.png`, `after-*.png` (ląd na morskim tle).

| Mapa | Ląd w masce | Co zadziałało | Co jeszcze nie |
|---|---|---|---|
| Tharn | 54,5% | ramka, kartusz „Tharn”, róża wiatrów, belka skali usunięte; trzy krainy w jednym kształcie | szczyt Skarngardu lekko podcięty (szary bliski pergaminowi), resztka belki skali dotykającej lądu |
| Morvane | 68,7% | ramka, róża, góry Skarnwall jako granica | fragment kartusza w lewym dolnym rogu i belki skali, bo dotykają lądu; to usuwa krok 6 (Vision), jeszcze niepodpięty |
| Mapa świata | 7,6% | ocean, kartusz, róża i skala usunięte; Tharn i Ymar jako dwa kontynenty | Velisse (zielony) częściowo ucięte |

Wniosek: automat daje mniej więcej 90% dobrego wyniku bez udziału użytkownika. Resztę domykają krok 6 (Vision, sprawdzony osobno) i ręczna korekta w Cartographerze. Pierwsza wersja z regionami (v1) i wersja bez modelu morza (v2) zostały odrzucone: pierwsza łapała morze, druga przeciekała przez pergamin do 95% obrazu.

## 6. Plan wdrożenia

1. `LandMask` w rdzeniu z testami na SampleWorld: punkty kartuszy i róż = nie ląd, piny miast = ląd, udział lądu w ustalonych granicach. Dołączenie kroku Vision.
2. `MapVersion.landMask`, zapis pliku, `lw-check` (istnienie, SHA, rozmiar zgodny z obrazem), migracja w tle.
3. Globe: alfa z maski, morze planety pod mapą świata, przycinanie dziecka maską rodzica, poziom szczegółu.
4. Cartographer: podgląd maski i pędzel korekty.
5. Odbiór: zrzuty Globu na Blood Legacy (cała planeta, Tharn, Morvane z bliska) przed i po, pomiar czasu liczenia maski dla 62 map w `lw-perf`.

Etapy 1 do 3 same rozwiązują problem ze zrzutów. Etap 4 jest dla map, na których automat się pomyli.

## 7. Ryzyka

- Mapy w innym stylu (Azgaar, Inkarnate, akwarela bez konturu brzegu) dadzą słabszą barierę. Dlatego korekta ręczna i tryb A jako zapas.
- Kraina w kolorze pergaminu (jasny Skarngard, piaskowy Ushtar) jest najtrudniejsza. Lepszy model koloru (Lab zamiast RGB) i ziarno z kilku regionów to pierwsze poprawki.
- Czas: prototyp liczy mapę 1200 px w ułamku sekundy; pełna rozdzielczość 4096 px będzie wolniejsza, stąd liczenie w tle i raz na wersję.
