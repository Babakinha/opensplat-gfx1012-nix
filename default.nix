{
  lib,
  stdenv,
  cmake,
  ninja,
  fetchFromGitHub,
  python3,
  opencv,
  nlohmann_json,
  nanoflann,
  glm,
  cxxopts,
  nix-update-script,
  config,
  # Upstream has rocm/hip support, too. anyone?
  #    meee meee :3c - Baba
  cudaSupport ? config.cudaSupport,
  cudaPackages,
  autoAddDriverRunpath,
  fetchpatch2,
  rocmSupport ? config.rocmSupport,
  rocmPackages,
}:
let
  version = "1.1.4";
  # Use a very custom torch
  ckPatches = [
    (fetchpatch2 {
      name = "gz-patch-1.patch";
      url = "https://github.com/GZGavinZhao/composable_kernel/commit/5465fcc9e25ab9828b9d34ce5d341a127ff8ea9e.patch";
      hash = "sha256-1NkUu0Lj0DFshEuE+QIbRi19kYVjB5sAWt2s4RS5WiE=";
    })
    (fetchpatch2 {
      name = "gz-patch-2.patch";
      url = "https://github.com/GZGavinZhao/composable_kernel/commit/3e23090b5b29d0eea3bbec0ee1b03a182894c831.patch";
      hash = "sha256-pmtTRAwc6+BGaHZINGhGGv5WdHodmp8jE0lVsOjqt8s=";
    })
  ];

  torch =
    (python3.pkgs.callPackage ./torch/source/default.nix {
      rocmSupport = true;
      gpuTargets = [ "gfx1012" ];
    }).overrideAttrs
      (old: {
        postPatch = (old.postPatch or "") + ''
          echo "Applying GZGavinZhao patchset to vendored composable_kernel..."
          pushd third_party/composable_kernel
          ${lib.concatMapStringsSep "\n" (p: "patch -p1 < ${p}") ckPatches}
          find include/ck/tensor_operation/gpu -name "*.hpp" -exec sed -i 's/defined(__gfx103__)/defined(__gfx101__) || defined(__gfx103__)/g' {} +
          popd
        '';
      });
  stdenv' =
    if cudaSupport then
      cudaPackages.backendStdenv
    else if rocmSupport then
      rocmPackages.stdenv
    else
      stdenv;
in
stdenv'.mkDerivation {
  pname = "opensplat";
  inherit version;

  src = fetchFromGitHub {
    owner = "pierotofy";
    repo = "OpenSplat";
    tag = "v${version}";
    hash = "sha256-u2UmD0O3sUWELYb4CjQE19i4HUjLMcaWqOinQH0PPTM=";
  };

  patches = [
    (fetchpatch2 {
      url = "https://github.com/pierotofy/OpenSplat/commit/7fb96e86a43ac6cfd3eb3a7f6be190c5f2dbeb73.patch";
      hash = "sha256-hWJWU/n1pRAAbExAYUap6CoSjIu2dzCToUmacSSpa0I=";
    })
  ];

  nativeBuildInputs = [
    cmake
    ninja
  ]
  ++ lib.optionals cudaSupport [
    cudaPackages.cuda_nvcc
    autoAddDriverRunpath
  ];

  buildInputs = [
    nlohmann_json
    nanoflann
    glm
    cxxopts
    torch.cxxdev
    torch
    opencv
  ]
  ++ lib.optionals cudaSupport [
    cudaPackages.cuda_cudart
  ]
  ++ lib.optionals rocmSupport [
    rocmPackages.clr
    rocmPackages.clr
    rocmPackages.hipblas
    rocmPackages.rocblas
    rocmPackages.rocthrust
    rocmPackages.rocprim
    rocmPackages.rocm-cmake
  ];

  hardeningDisable = [ "all" ];

  preConfigure = lib.optionalString rocmSupport ''
    # TODO: Idk if even half of this stuff applies or is detected, i just put it on make sure xp
    export NIX_CFLAGS_COMPILE="$NIX_CFLAGS_COMPILE -D_GLIBCXX_USE_CXX11_ABI=1"

    export CXXFLAGS="-D__HIP_PLATFORM_AMD__=1 -fno-vectorize -fno-slp-vectorize -g $CXXFLAGS"
    export CMAKE_ARGS="-DGPU_RUNTIME=HIP -DGPU_TARGETS=gfx1012 -DUSE_HIP=ON -DGSPLAT_USE_HIP=ON"
    export CMAKE_HIP_FLAGS="-mno-dpp-combined -fno-vectorize -fno-slp-vectorize -g"

    export TORCH_CUDA_ARCH_LIST="${lib.concatStringsSep ";" python3.pkgs.torch.cudaCapabilities}"
    export PYTORCH_ROCM_ARCH="gfx1012"
    export AMDGPU_TARGETS="gfx1012"
    export GPU_TARGETS="gfx1012"
    export GPU_ARCHS="gfx1012"
    export HIP_PLATFORM="amd"
    export USE_HIP="ON"

    export CPATH="${rocmPackages.rocthrust}/include:${rocmPackages.rocprim}/include:$CPATH"

    export CMAKE_PREFIX_PATH="${rocmPackages.clr}:${rocmPackages.hipblas}:${rocmPackages.rocblas}:${rocmPackages.rocthrust}:$CMAKE_PREFIX_PATH"
    export ROCM_PATH="${rocmPackages.clr}"
    export HIP_PATH="${rocmPackages.clr}"
  '';

  postPatch = ''
    # gfx1012 cant handle this?
    substituteInPlace simple_trainer.cpp \
      --replace "outImg.requires_grad_();" "// outImg.requires_grad_();"

    # just to make sure
    sed -i '1i #define USE_HIP 1' simple_trainer.cpp

  '';

  cmakeFlags = [
    (lib.cmakeBool "CMAKE_SKIP_RPATH" true)
    (lib.cmakeFeature "FETCHCONTENT_TRY_FIND_PACKAGE_MODE" "ALWAYS")
  ]
  ++ lib.optionals cudaSupport [
    (lib.cmakeFeature "GPU_RUNTIME" "CUDA")
    (lib.cmakeFeature "CUDA_TOOLKIT_ROOT_DIR" "${cudaPackages.cudatoolkit}/")
  ]
  ++ lib.optionals rocmSupport [
    (lib.cmakeFeature "CMAKE_C_COMPILER" "hipcc")
    (lib.cmakeFeature "CMAKE_CXX_COMPILER" "hipcc")
    (lib.cmakeFeature "CMAKE_PREFIX_PATH" "${rocmPackages.clr};${rocmPackages.hipblas}")
    (lib.cmakeFeature "hip_DIR" "${rocmPackages.clr}/lib/cmake/hip")
    (lib.cmakeFeature "HIP_ROOT_DIR" "${rocmPackages.clr}")
    (lib.cmakeFeature "CMAKE_HIP_ARCHITECTURES" "gfx1012")
    (lib.cmakeFeature "AMDGPU_TARGETS" "gfx1012")
    (lib.cmakeFeature "GPU_TARGETS" "gfx1012")
    (lib.cmakeFeature "GPU_ARCHS" "gfx1012")
    (lib.cmakeFeature "GPU_RUNTIME" "HIP")
    (lib.cmakeFeature "GSPLAT_USE_HIP" "ON")
    (lib.cmakeFeature "USE_HIP" "ON")

    # Doesnt work on Debug????????
    # (lib.cmakeFeature "CMAKE_BUILD_TYPE" "Debug")
    (lib.cmakeFeature "CMAKE_BUILD_TYPE" "Release")
  ];

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Production-grade 3D gaussian splatting";
    homepage = "https://github.com/pierotofy/OpenSplat/";
    license = [
      # main
      lib.licenses.agpl3Only
      # vendored+modified gsplat
      lib.licenses.asl20
    ];
    maintainers = [
      lib.maintainers.jcaesar

      # GFX1012 patch author thingy
      {
        email = "baba@baba.pet";
        github = "babakinha";
        githubId = 59146844;
        matrix = "@babakinha:matrix.org";
        name = "Baba";
      }
    ];
    platforms = lib.platforms.linux ++ lib.optionals (!cudaSupport) lib.platforms.darwin;
  };
}
