# Carvera-communitycontroller en 3D-machineweergave

Onderzoek en implementatie: 6 oktober 2026. Open **Controller** in de werkbalk, **Board → Machine Controller** (⇧⌘M), of **Fabrication → Export → Open 3D machine controller**.

## Wat de communitycontroller doet

De [Carvera Community Controller](https://github.com/Carvera-Community/Carvera_Controller) is een zelfstandige controller voor Makera-machines. De onderzochte bronversie is `63da3c0a8ab6bca2563ff4c2aadb7ab5323335bf`.

| Onderdeel | Gecontroleerd gedrag | Cupria |
|---|---|---|
| Netwerk | TCP 2222; handmatig adres mogelijk | IP/hostname en instelbare poort; expliciete verbindknop |
| Ontdekking | Luistert naar UDP-advertenties op 3333 | Nog geen automatische ontdekking; neem het adres over uit de controller |
| USB | Serieel, standaard 115200 baud, 8N1, zonder flow control | Lijst van lokale `/dev/cu.*`-apparaten; exclusieve toegang; geen baud-upgrade of resetpuls |
| Protocolkeuze | Tekst-echo detecteert Smoothie; anders Makera framing | Echo-probe, tekst- of binaire statusquery, verbinding pas als status ontvangen is |
| Binaire frames | Header `8668`, lengte, type, payload, CRC16, footer `55AA` | Begrensde decoder, CRC-validatie, ondersteuning voor gesplitste/opeenvolgende statusframes |
| Status | `MPos`, `WPos`, `T`, `S`, `F`, `R`, `C` | Machine-/werkpositie, toolnummer, toerental en status; extra assen worden niet als XYZ gelezen |
| Bediening/upload | MDI, jogging, kalibratie, bestandsoverdracht, programma starten | Bewust buiten deze statusmonitor; overdracht naar de communitycontroller blijft beschikbaar |

Bronnen: [WIFIStream.py](https://github.com/Carvera-Community/Carvera_Controller/blob/63da3c0a8ab6bca2563ff4c2aadb7ab5323335bf/carveracontroller/WIFIStream.py), [USBStream.py](https://github.com/Carvera-Community/Carvera_Controller/blob/63da3c0a8ab6bca2563ff4c2aadb7ab5323335bf/carveracontroller/USBStream.py), [detectie](https://github.com/Carvera-Community/Carvera_Controller/blob/63da3c0a8ab6bca2563ff4c2aadb7ab5323335bf/carveracontroller/protocols/detector.py), [framing](https://github.com/Carvera-Community/Carvera_Controller/blob/63da3c0a8ab6bca2563ff4c2aadb7ab5323335bf/carveracontroller/protocols/framing.py).

De firmware zet XYZ en voeding via `from_millimeters` om naar de actieve eenheid. Het derde getal in `C:` geeft inchmodus aan. Cupria normaliseert bekende inchwaarden naar millimeters. Zonder eenheidsinformatie toont de monitor de waarden met een expliciet label en blijft de live spindel verborgen. Zie [Kernel.cpp, firmwareversie 2fd69ee](https://github.com/Carvera-Community/Carvera_Community_Firmware/blob/2fd69ee0542e75f1ad0561e93317308c32ebe863/src/libs/Kernel.cpp).

## Wat Fusion inspireerde

Fusion maakt onderscheid tussen machinekeuze, werkstukplaatsing en simulatie. Een gekoppeld model kan machinebeweging en botsingscontrole toevoegen aan de visualisatie. Dat vereist gevalideerde kinematica en geometrie. Zie [Autodesk: machine instellen](https://www.autodesk.com/support/technical/article/caas/sfdcarticles/sfdcarticles/How-to-setup-machine-tool-simulation-in-Fusion-CAM.html) en [simulatie](https://help.autodesk.com/view/fusion360/ENU/?contextId=MFG-REF-SIMULATION).

Cupria neemt de ruimtelijke context over: een native SceneKit-model met bed, raster, behuizing, portaal, spindel, PCB, afvalplaat, werk-nulpunt en freesbaanoverlay. Perspectief, bovenaanzicht, vooraanzicht, vrij draaien, zoomen en camera-reset maken de opstelling inspecteerbaar. Behuizing, spindel en freesbanen kunnen afzonderlijk verborgen worden.

Het model is een eigen, procedurele schematische illustratie. Het is geen geïmporteerd Makera-CAD-model en heeft geen gevalideerde mechanische kinematica. Alleen het ingestelde werkbereik en werkstuk hebben maatvoering. De Air-preset gebruikt 300 × 200 × 130 mm; de Carvera-preset 360 × 240 × 140 mm. Andere CNC-profielen gebruiken hun ingestelde XY-bereik en een aanpasbare Z-hoogte. Bronnen: [Makera Air-specificaties](https://eu.makera.com/products/carvera-air) en [Makera modelvergelijking](https://www.makera.com/blogs/cnc-buying-guide/carvera-carvera-air-which-desktop-cnc-is-right-for-you).

![Offline render van het productie-machinemodel](images/machine-controller/Perspective.png)

Dit is een off-screen render van dezelfde SceneKit-code als het controllervenster, geen screenshot van een uitgevoerde GUI-test.

## Gebruik

1. Kies het machineprofiel en controleer de PCB-setup in Fabrication. Open Controller. Het model werkt ook zonder verbinding.
2. Stel **Stock X/Y** in vanaf de linker voorkant van het bed en geef de afvalplaathoogte op. **Save placement** bewaart dit in het project. De bestaande artwork-offset blijft een afzonderlijke CAM-instelling.
3. Gebruik **Build toolpath overlay** voor de geplande job. De inspectieschuif verplaatst een marker langs de XY-punten op het PCB-oppervlak; dit is geen NC-afspeelsimulatie. Grote overlays zijn begrensd tot 100.000 segmenten; inspectie tot 50.000 punten. Die limieten veranderen de NC-uitvoer niet.
4. Verbreek de verbinding van andere controllers. Kies Network en het machineadres, of USB en het juiste apparaat. Klik **Connect for status**. Er wordt niets automatisch verbonden bij het starten van Cupria.
5. Om de live spindel te zien: voer onder **Register live machine coordinates** de gemeten machinecoördinaten van het bednulpunt in en bevestig. De relatie is `bedpositie = MPos − bednulpunt`. Deze registratie geldt alleen voor het gekozen machineprofiel; een gewijzigde plaatsingswaarde maakt de bevestiging ongeldig.
6. **Align stock to reported work zero** kan de preview bijwerken uit verse MPos/WPos-data nadat het bed geregistreerd is. Deze actie vereist een ongeroteerd werkstelsel; een geroteerd stelsel krijgt een melding. Geen van deze knoppen zet een nulpunt in de machine.
7. **Open Community Controller…** verbreekt eerst Cupria's verbinding en laat de geïnstalleerde app kiezen. Upload en uitvoering verlopen vervolgens daar met het geëxporteerde Cupria-jobpakket.

## Gedrag bij fouten

Alleen echo en statusqueries kunnen verzonden worden; er is geen willekeurig commandoveld. De code start geen frees, beweging, reset, homing of upload. Netwerkadressen en seriële paden worden gevalideerd. Een TCP-socket die open is zonder geldige status wordt niet als een werkende verbinding gepresenteerd. Na 2,5 seconden zonder status verdwijnt de live spindel; na acht seconden sluit de verbinding. Verbindingsverlies verwijdert de actuele status. Een nieuwe verbinding begint met een lege decoder en nieuwe protocolherkenning. Het sluiten van het controllervenster verbreekt de verbinding.

De weergave signaleert stock buiten het ingestelde werkbereik en een geregistreerde machinepositie buiten dat bereik. Dit zijn plaatsingscontroles, geen botsingsdetectie. Clamps, werkelijke gereedschapslengtes, snijdieptegangen, rapids, draaikinematica en materiaalafname worden niet gesimuleerd.

## Lokale verificatie

128/128 lokale checks geslaagd; [volledig testrapport](../audit/controller-tests.json). De extra USB-herverbindingstest ontdekte teruggeëchode firmwaretekst tijdens afsluiten. De poort blijft nu zonder echo bij het sluiten en geeft exclusieve toegang vrij voordat een volgende verbinding slaagt.

- Parser: units, extra assen, ongeldige getallen, dubbele velden, CRC-fouten, gesplitste frames, aaneengesloten frames, grote input en genegeerde bestandstransferframes.
- Protocol: statusquery byte-voor-byte vergeleken met de community-encoder en een onafhankelijke CRC-checkvector.
- Werkelijke transportcode: TCP-loopback voor tekst en Makera framing; USB via een lokale pseudo-terminal. Fixtures controleren dat alleen probe/statusbytes worden verstuurd. Herverbinding wisselt van protocol en een verbroken socket levert een foutstatus.
- Geometrie: machine-/werkcoördinaten, geen dubbele CAM-offset, stock-fit, registratie, werk-nulpuntuitlijning en compatibiliteit met bestaande projectbestanden.
- Native app: debug-/releasebuild; perspectief-, boven- en vooraanzicht visueel beoordeeld via `scripts/render-machine-preview.sh`.
- Volledige nieuwe GUI-kliktest is nog niet bevestigd: de native bedieningstool meldt een vergrendelde Mac. Geen fysieke machine is aangesloten of bewogen.

De protocolimplementatie en het machinemodel zijn nieuw geschreven in Swift; Python-code en assets uit de GPL-communitycontroller zijn niet gebundeld. Credits en gepinde referenties staan in [CREDITS.md](../CREDITS.md). GitHub Actions blijft uit; alle checks draaien lokaal.
