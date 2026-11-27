# Rain on the Window

![screenshot](https://raw.githubusercontent.com/dudedagger42/solidcraft-rain/v4.0.1/screenshots/effect.png)

Rain running down a frosted window over a city at night, behind the model. Drops land on the
glass, merge, grow heavy and run down, leaving wiped trails in the fog and small beads behind.

This is the 4.0.0 port of the all-in-one "Rain on the window" look, written as a SolidCraft
plugin (shader only, no code).

## Install

Needs SolidCraft 0.49.1 or newer.

1. Open Preferences > Plugins > Install plugin...
2. Pick `rain-4.0.1.zip`.
3. On the "Rain on the Window" card, tick "Background effect: Rain on the window".

## Settings

Both are sliders on the plugin card, from 0 to 100.

- **Rain amount (%)**, default 60. How often new rain lands on the glass. 0 is dry (the drops
  already on the glass stay and run off); 100 is a downpour.
- **Brightness (%)**, default 100. Overall brightness of the picture behind the glass. 0 is nearly
  black; 100 is full.

## What differs from the 0.48 all-in-one version

- The drops are simulated in the shader, on a grid of cells (about 0.02 window heights a cell,
  one drop at most per cell), not as free-floating drops on the CPU. Density and merging look the
  same but are not identical, and a drop that lands in an occupied cell joins the drop there.
- The simulation runs in fixed steps of 1/30 s. A window that is behind another window runs at
  about a third of the speed, so the rain slows down when the window is not in front.
- The sliders show plain numbers in the card (0 to 100) with no step size, and the card's on/off
  check box is the host's ("Background effect: Rain on the window").
- The picture covers the 3D view from its centre; it does not follow the window's own zoom or pan.
- The picture (`rain-city.jpg`) is the all-in-one build's picture.
- The card has no Choose... button for the picture in this version; the picture is fixed.

Files: `plugin.json`, `rain.wgsl`, `rain-city.jpg`, `README.md`, `LICENSE`.
