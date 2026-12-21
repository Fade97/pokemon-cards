# Sunprint capture lab

Open [index.html](index.html) directly in a browser. The prototype follows the
[Sunprint scanner](../../screenshots/sunprint/README.md) on the development branch.
At 660 px and wider the camera and expanded sheet share one session side by side.
On a phone, tap **Labels** to open the sheet.

1. Choose a card type, sleeve and holder. **No card** keeps the entire frame and
   clears both protection fields. The demo changes the sample to show the selection.
2. Tap the shutter to add an example. The labels stay selected for a batch.
   For **Split card**, capture the first half and the second in sequence to link
   them, or select **Together** for a single photo of both halves.
3. Tap the photo count to review and relabel a shot. Undo removes the latest shot.
   The three initial examples illustrate the history.
4. **Gallery** opens a local image. **Capture options → Use device camera** requests
   the rear camera through the mobile file picker where supported. Check the
   labels and press the shutter to add the image to the session.

The scanner, light and sample sleeves are simulated. The prototype performs no
recognition and sends no photos to the app or backend. Reloading discards this
session. Sample art loads from TCGdex and requires internet access. Card artwork
© Pokémon. The embedded Schibsted Grotesk subset and license come from the
[Sunprint study](../sunprint/index.html).
