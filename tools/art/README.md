# The pictures of the Forgotten Field

`journey/Art/` holds the only pictures Clawper brings along. All of them are our own work, made by these scripts.
Work in a copy of the project's `journey` folder, so that nothing half done gets into the app:

```
work/journey      a copy of journey/
work/blender      the scripts of one of the two folders here
work/bake         (the car only) what is reckoned on the way
```

**The jungle's edge** (`field/`, needs Blender and Python with numpy and Pillow)

1. `FieldGrow.swift` grows the plants and writes them to `blender/plants/`; its first lines say how.
2. In `work`: `Blender --background --factory-startup --python blender/jungle.py -- 1.0 128` paints three strips (about a minute on an M3).
3. In `work`: `python3 blender/pack.py` packs them into `journey/Art/field_*.jpg`. `look.py` shows one strip.

**The car's paint, moss and creepers** (`car/`, needs Python with numpy, OpenCV and Pillow, and clang)

1. `JOURNEY_CAR_DUMP=bake/car.mesh` with any test picture of the field writes the car's body.
2. In `work/blender`: `python3 fcar_grow.py` lets moss and ivy grow, `python3 fcar_bake.py all` paints the rest (about a minute).
