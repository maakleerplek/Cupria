# KiCad LED badge

The Cupria example board (50 × 40 mm LED badge) as a KiCad 8 output set, to try the board import without a board of your own:

- drag this folder (or a zip of it) onto Cupria, or use the folder import button;
- check the **Bord herkend** card, then **Plan alle toolpaths**;
- export one program with a pause for the solder mask (see `docs/CARVERA-AIR-QUICKSTART-NL.md`).

| File | Content |
|---|---|
| `led-badge-F_Cu.gbr` | top copper (`Copper,L1,Top`) |
| `led-badge-Edge_Cuts.gbr` | board outline and the lanyard cut-out (`Profile,NP`) |
| `led-badge-F_Mask.gbr` | solder-mask openings: the pads only, each 0.05 mm larger (`Soldermask,Top`) |
| `led-badge-PTH.drl` | plated holes and the slot (`Plated,1,2,PTH`) |
| `led-badge-NPTH.drl` | the four Ø3.2 mounting holes (`NonPlated,1,2,NPTH`) |
| `led-badge-job.gbrjob` | board thickness 1.6 mm, size, layers |

The names and Gerber X2 headers follow KiCad 8. The files are not a KiCad export: Cupria writes them from its built-in example (`ExampleBoard.files()`), the geometry going through the normal Gerber and Excellon exporters, and the built-in example loads through the same import. Do not edit them by hand. After changing the example run `./scripts/make-kicad-example.sh` from the repository root and commit the result; a core check fails when the folder is out of date. It is demonstration artwork, not a tested production board.
