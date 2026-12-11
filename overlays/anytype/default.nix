{ final, prev }:

let
  # Tantivy 1.0.6 uses APIs removed in zstd 1.6; keep both builds on 1.5.7.
  zstdCompat = prev.zstd.overrideAttrs (old: {
    version = "1.5.7";
    src = final.fetchFromGitHub {
      owner = "facebook";
      repo = "zstd";
      rev = "v1.5.7";
      hash = "sha256-tNFWIT9ydfozB8dWcmTMuZLCQmQudTFJIkSr0aG7S44=";
    };
    # Upstream sets postPatch only when building the shared library.
    postPatch = prev.lib.optionalString (old.postPatch != "") ''
      substituteInPlace build/cmake/CMakeLists.txt \
        --replace-fail 'message(SEND_ERROR "You need to build static library to build tests")' ""
      substituteInPlace build/cmake/tests/CMakeLists.txt \
        --replace-fail 'libzstd_static' 'libzstd_shared'
      sed -i \
        "1aexport ${prev.lib.optionalString prev.stdenv.hostPlatform.isDarwin "DY"}LD_LIBRARY_PATH=$PWD/build_/lib" \
        tests/playTests.sh
    '';
  });
  zstd = if prev.lib.versionAtLeast prev.zstd.version "1.6" then zstdCompat else prev.zstd;
  tantivyCompat = prev.tantivy-go.override { zstd = zstdCompat; };
  # buildGoModule runs Go tests before fixup can add the zstd runtime path.
  zstdRpath = " -rpath ${prev.lib.getLib zstd}/lib";
  heart =
    if prev.lib.versionAtLeast prev.zstd.version "1.6" then
      prev.anytype-heart.override {
        zstd = zstdCompat;
        tantivy-go = tantivyCompat;
      }
    else
      prev.anytype-heart;
  cli =
    if prev.lib.versionAtLeast prev.zstd.version "1.6" then
      prev.anytype-cli.override {
        zstd = zstdCompat;
        tantivy-go = tantivyCompat;
      }
    else
      prev.anytype-cli;
in
{
  # Override anytype-heart from nixpkgs with the patch from PR #3220
  # https://patch-diff.githubusercontent.com/raw/anyproto/anytype-heart/pull/3220.patch
  anytype-heart = heart.overrideAttrs (oldAttrs: rec {
    version = "0.50.17";
    vendorHash = "sha256-n0fcWzUSv4AuAbepWPk5c8DldClQX+Juo3MLca+tLV4=";
    env = oldAttrs.env // prev.lib.optionalAttrs prev.stdenv.hostPlatform.isLinux {
      NIX_LDFLAGS = oldAttrs.env.NIX_LDFLAGS + zstdRpath;
    };
    src = final.fetchFromGitHub {
      owner = "anyproto";
      repo = "anytype-heart";
      tag = "v${version}";
      sha256 = "sha256-2DXYpBc14z+q+kJNLScWSTqVSObolj/80FrVEwNU4cY=";
    };
    # patches = (oldAttrs.patches or [ ]) ++ [
    #   (final.fetchurl {
    #     url = "https://patch-diff.githubusercontent.com/raw/anyproto/anytype-heart/pull/3220.patch";
    #     hash = "sha256-YkpfoZiu9RjDqxzOZd4w1w9rVg+1Ema4zwb8NNtcB3c=";
    #   })
    # ];
  });

  # Override anytype-cli from nixpkgs to use v0.3.6
  # and patch go.mod to use the locally patched anytype-heart source
  anytype-cli = cli.overrideAttrs (oldAttrs: rec {
    version = "0.3.6";
    src = final.fetchFromGitHub {
      owner = "anyproto";
      repo = "anytype-cli";
      tag = "v${version}";
      sha256 = "sha256-T/mdF+pzApm15Cg2g1ybgU7pEHLsTC4jD7WuXzNqM2M=";
    };
    # Set vendorHash to null to force go mod tidy after go.mod modifications
    vendorHash = "sha256-ufOSCNpBExmuhqiFwyyyVbDNf3xr+m9m8mWw9gZc8r4=";
    env = oldAttrs.env // prev.lib.optionalAttrs prev.stdenv.hostPlatform.isLinux {
      NIX_LDFLAGS = oldAttrs.env.NIX_LDFLAGS + zstdRpath;
    };
    preBuild = oldAttrs.postPatch or "" + ''
      echo 'preBuild - rewriting go.mod'
      # Patch go.mod to use the locally patched anytype-heart source from nix store
      go mod edit -replace github.com/anyproto/anytype-heart="${final.anytype-heart.src}"
      go mod tidy
    '';
  });
}
