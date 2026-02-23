```bash
# --cores 8 is so you dont run out of ram or crash while building pytorch XP
nix-build -E "let pkgs = import <nixpkgs> {} ; in pkgs.callPackage ./default.nix { rocmSupport = true; cudaSupport = false;}" --max-jobs 1 --cores 8
```
