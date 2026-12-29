# Dungeon scenes

One panorama per dungeon or wing of the Daily Reals view
(`Plugins/Instances/RealsView.lua`, #771): whole in the preview, a strip of it
in the dungeon's name cell. The owner's art (2026-12-28).

The name is `scene-dungeon-<key>.tga`, where `<key>` is the row's `key` in
`Plugins/Instances/RealsData.lua`. `tests/test_realsview.lua` checks that every
row has its file, in this format.

**1024×512, 32-bit uncompressed TGA**, the 3:1 image in the top two thirds and
black below: the raid scenes' format (`Media/Raids/README.md`), twice as large
because the preview is about 800 pixels wide on a 4K screen. A row without a
file gets a plain band.
