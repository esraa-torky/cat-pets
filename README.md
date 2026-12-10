# Cat Pets 🐈

Cartoon versions of your own cats that live on your Mac desktop. They walk along the bottom of
the screen, sit, nap, talk in little speech bubbles and react to your mouse pointer. Each cat has
its own look and personality.

Add a few photos of your cat and the app works out the coat on its own: pattern, colours, eye
colour and whether the cat has long hair. It all runs on your Mac with Apple's Vision framework.
No photo ever leaves your computer.

![Three cartoon cats walking, sitting, sleeping and being picked up](previews/cats.png)

## Features

![The My Cats window: a cat's cartoon, its photos, name, personality and coat settings](previews/my-cats-window.png)

- **Lives in the menu bar.** Show or hide the cats, change their size (Tiny to Large), give them
  treats, open My Cats or turn on Start at Login.
- **Make your own cats.** The My Cats window lets you add cats, name them, pick a personality,
  write things they say, and set the coat: pattern (solid, tabby, tortie, calico, tuxedo), colours,
  long hair, white chest, white paws, a two-tone face, senior cat, size and build.
- **Reads your photos.** Drop photos into a cat and press **Read Colours from Photos**. Undo puts
  the old look back.
- **Play with them.** Click a cat to poke it, drag it to pick it up and drop it, or choose
  **Treat time! 🐟** and every cat runs to your pointer.
- **Easy on the battery.** All cats share one window that never moves; each cat is a layer inside
  it, so macOS doesn't have to track moving windows. Walking frames are drawn once and reused,
  resting cats redraw 8 times a second, and nothing runs while the cats are hidden or the screen
  is asleep. 30 frames a second, 15 in Low Power Mode.

## Personalities

Each personality has something you can see it do:

| Personality | What it does |
|---|---|
| Sweet | Friendly and easy-going. The all-rounder. |
| Lazy | Naps about half the time and walks slowest. |
| Playful | Fastest walker; hops about 10 times a minute. |
| Curious | Follows your pointer around and checks it out briefly. |
| Cuddly | Walks to your pointer and sits there for 10–20 seconds. |
| Grumpy | Gets up and stomps off when your pointer comes close. |
| Chatty | Talks about 6 times a minute; the others talk once or twice. |

These numbers come from the built-in simulator, which runs every personality for 10 minutes of
fake time without a screen:

```bash
CatPets.app/Contents/MacOS/CatPets --simulate
```

## How the photo reading works

For each photo (up to 24, read in parallel):

1. `VNRecognizeAnimalsRequest` finds the cat. If it misses (odd angle, curled-up cat), the box
   around the skeleton from `VNDetectAnimalBodyPoseRequest` is used instead.
2. `VNGenerateForegroundInstanceMaskRequest` cuts the cat out from the background.
3. The fur pixels are converted to CIE Lab, and the shares of white, black and ginger fur decide
   the pattern. Dark and light slices give the stripe and chest colours.
4. The eye and nose points from the pose give the eye colour and nose colour.
5. **Long hair:** short fur is full of fine detail, while long fur is smooth up close and only
   shows texture at the scale of its strands. The ratio of fine to coarse texture, measured
   relative to the size of the cat's face, separates the two.

Results from all photos are combined with medians, so one bad photo doesn't spoil the result.
To see what the reader finds in a folder of photos:

```bash
CatPets.app/Contents/MacOS/CatPets --detect path/to/photos --out detected.png
```

## Build

You need macOS 14 or later and the Xcode command-line tools (`xcode-select --install`).

```bash
./build.sh
```

```bash
open CatPets.app
```

`build.sh` builds a universal app (Apple silicon and Intel) from the single source file
`CatPets.swift` and draws its icon. No Xcode project or dependencies.

Your cats are stored in `~/Library/Application Support/Cat Pets/Cats/`, one folder per cat with a
`character.json` and its photos.

## Other command-line options

| Option | What it does |
|---|---|
| `--preview out.png` | Draws every cat in every pose |
| `--icon dir.iconset` | Draws the app icon |
| `--snapshot out.png [cat]` | Saves a picture of the My Cats window |

## License

MIT
