# Lorewright: przykładowy świat „The Saltmarch Cycle” (etap 0, 8.12.2026)

> Od 9.12.2026 to zamrożony fikstur testowy: samotesty `lw-check` czytają ten folder. Przykładowym światem aplikacji jest Blood Legacy w `SampleWorld/` (zob. `docs/SAMPLE-WORLD.md`).

Ten sam świat co w makietach. Ma trzy zadania z planu (sekcja 7.5): demo po pierwszym uruchomieniu, przewodnik po funkcjach i **stały zestaw testów Strażnika** dla każdego wydania. Cała treść jest wymyślona od zera na potrzeby projektu, więc można ją dołączyć do aplikacji bez sprawdzania licencji. Język treści: angielski (jak interfejs).

## Pliki

| Plik | Co zawiera |
|---|---|
| `world.json` | Kalendarz (12 miesięcy po 30 dni, era AR), prędkości podróży, 33 wpisy (17 osób, 2 rody, 8 miejsc ze współrzędnymi w milach, 3 grupy, pojęcie, 2 przedmioty), 14 faktów z okresami ważności i statusami, 10 zdarzeń z przyczynami, jeden wyjątek „on purpose” |
| `manuscript/*.md` | Rękopis: 2 tomy, 9 scen, 2 374 słowa. Nagłówek sceny: data świata, miejsce, punkt widzenia, osoby na scenie |
| `key.json` | Klucz: 9 błędów dla reguł, 1 sprzeczność celowa, 4 błędy dla sprawdzenia AI, 10 pułapek, oczekiwane propozycje importu |
| `notes-import.md` | Stare notatki do testu Skrzynki importu: nowe wpisy, znane fakty i dwie sprzeczności z kanonem |
| `families.ged` | Rody Morrow i Dask w GEDCOM 5.5.1, daty jako fraza i w polu `_WDATE`; plik tworzy `check.py` |
| `check.py` | Wzorcowe reguły Strażnika (plan, M7 A) i porównanie z kluczem; tylko biblioteka standardowa Pythona |

## Zaplanowane błędy

Reguły deterministyczne (muszą zostać znalezione bez AI):

| Nr | Reguła | Scena | Błąd |
|---|---|---|---|
| R1 | postać nie żyje | b1-c02-s1 | Bren na scenie pożaru w 603, utonął w 601 |
| R2 | dwa miejsca | b2-c06-s1 | Teodor podpisuje księgę w Port Calder, a w kanonie zimuje w Hallowmere |
| R3 | podróż | b2-c07-s2 | 140 mil w 4 dni, konno potrzeba 4,7 dnia |
| R4 | wiek | b2-c07-s2 | „barely twenty”, Ilvane ma 24 lata |
| R5 | relacja | b2-c07-s2 | Corin nazwany bratem Ilvane, a jest kuzynem |
| R6a | cecha | b2-c07-s1 | brązowe oczy Teodora, w kanonie szare |
| R6b | cecha | b2-c05-s1 | blizna na prawej dłoni, w kanonie na lewej |
| R6c | władza w czasie | b1-c02-s2 | Gildia rządzi Port Calder w 605, a w kanonie od 608 |
| R7 | przyczyna po skutku | dane | Teodor ogłoszony dziedzicem dzień przed śmiercią Brena |

Celowa sprzeczność: zielona pieczęć w b2-c07-s2 to fałszerstwo, wokół którego kręci się tom 2. Strażnik ma ją znaleźć raz, a po oznaczeniu „It Is on Purpose” więcej nie zgłaszać.

Dla sprawdzenia AI (reguły tego nie złapią): śmierć matki „zanim Ilvane umiała chodzić” wbrew datom (A1), przejście przez zamkniętą zimą przełęcz (A2), róże w Frost przy gorących źródłach, czyli przypadek do wyjaśnienia, a nie zgłoszenia (A3), wiedza bohaterki o kolorze wosku, zanim go zobaczyła (A4).

Pułapki, czyli miejsca, które nie mogą zostać zgłoszone: wspomnienie zmarłego Brena, Maelis o statusie „to decide”, wiek z notatek o statusie „draft”, trzy poprawne wieki i jedna poprawna relacja, podróż na granicy możliwości (8,7 dnia z 9), poprawna władza Gildii w 611, wizyta w mieście przy „lives in” bez stałego pobytu, szary wosk w 600.

## Wynik skryptu wzorcowego

```
World: 33 entries, 14 facts, 10 events; manuscript 9 scenes, 2374 words.
GEDCOM: families.ged, 16 people, 4 families.
Rule errors found: 9/9  missed: none
On purpose found and marked: 1/1
Traps sprung: 0/10
Unexpected reports (false alarms): 0
```

Sprawdziłem osobno, że pułapki naprawdę przechodzą przez reguły (wzorce wieku i relacji je znajdują, wynik jest poprawny), a nie są pomijane.

**Czego ten wynik nie dowodzi:** skrypt i dane pisałem razem, więc pasują do siebie z założenia. Wynik pokazuje tylko, że zestaw jest spójny: każdy zaplanowany błąd da się wykryć z samych danych, a pułapki nie wywołują fałszywych alarmów. Aplikacja ma przejść ten sam klucz własnym kodem (odbiór etapu 3). Wzorce wieku i relacji są proste i działają tylko po angielsku; w aplikacji potrzebne są odmiany i aliasy z korpusu (plan, etap 3).

## Uruchomienie

```bash
cd Fixtures/saltmarch-world && python3 -I check.py
```

Kod wyjścia 0 oznacza: wszystkie błędy z klucza znalezione, sprzeczność celowa oznaczona, żadna pułapka nie zgłoszona, brak innych zgłoszeń.

## Do zrobienia przed dołączeniem do aplikacji

- Mapa świata: teraz tylko współrzędne w milach. Plan zakłada mapę z Azgaara (licencja MIT, sprawdzić przed dołączeniem) albo własną, z miejscami ustawionymi według `coords`.
- Rozbudowa do „kilkudziesięciu wpisów” z planu jest spełniona (33); rękopis można wydłużyć, gdy powstanie przewodnik po aplikacji.
- Otworzyć `families.ged` w Gramps (odbiór etapu 2).
