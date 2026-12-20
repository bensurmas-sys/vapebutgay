<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./README/vapelogo-white.png">
    <source media="(prefers-color-scheme: light)" srcset="./README/vapelogo-dark.png">
    <img alt="vape logo" src="./README/vapelogo.png">
  </picture>
</p>
<h2 align="center">
  A Roblox script built from the ground up for your precise needs!
  <br/>
  Rise up to the top while remaining completely untouchable.
</h2>

## Contacts
[Discord](https://discord.gg/VZEQJxMSnG)
<br/>
[Youtube](https://youtube.com/c/7GrandDadVape)

## Usage
1. Download the specific scripting utility of your choice.
2. Execute the provided loadstring below.
```luau
loadstring(game:HttpGet("https://raw.githubusercontent.com/bensurmas-sys/vapebutgay/main/loader.lua", true))()
```

This public build targets **Killstreak FFA** (`123238318158798`). The loader pulls the fork's built runtime from `dist/newvape/`; the original source and credits remain in this repository.

The universal bundle is pruned to the original **Render** and **Legit** visual/HUD modules plus **Xray**; upstream movement, combat, utility, and other world modules are not included. The game-specific Killstreak FFA modules remain.

On first run, the loader seeds the creator's saved Killstreak FFA config (`default123238318158798.txt`) and UI layout if those files are missing. Toggling modules/options in the Vape GUI then saves the user's own config locally. Existing profiles are never overwritten by the loader. To restore the shipped preset later, delete `newvape/profiles/default123238318158798.txt` and `newvape/profiles/10777546554.gui.txt`, then run the loader again.

## Possible Issues
Half of the time its usually the scripting utility at fault, please make sure the utility meets certain quality standards such as.
1. Supporting file functions & the debug library.
2. Not implementing lua generated / half baked versions of such functions resulting in unintended behavior.
3. Maintaining the same behavior across all usages of said functions.
### User Issues
If its not the supposed utility at fault, please try some troubleshooting steps.
1. Deleting the newvape folder (WITH THE GAME CLOSED).
2. Making sure you have connection to [the main loadstring.](https://raw.githubusercontent.com/7GrandDadPGN/VapeV4ForRoblox/refs/heads/main/NewMainScript.lua)
3. Ensuring no external script is conflicting with vape.

## Developers & Credits
[7GrandDad](https://github.com/7GrandDadPGN) - Lead maintainer of the project - vaperoblox on Discord
<br/>
[rce-incorporated](https://github.com/rce-incorporated/Fiu) - Luau bytecode disassembly with modifications
<br/>
[Egor Skriptunoff, boatbomber, and howmanysmall](https://devforum.roblox.com/t/open-source-hashlib/416732/1) - HashLibrary for Luau
<br/>
[Vernumerator](https://devforum.roblox.com/t/predict-projectile-ballistics-including-gravity-and-motion/1842434) - Projectile prediction for Roblox
