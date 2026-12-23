# Dependencies

UTM is built upon QEMU, SPICE, and various libraries that those projects depend on. To support building as an Xcode project, we designed a custom build system that creates Xcode compatible frameworks from autoconf and meson projects.

## `build_dependencies.sh`

The build script sets up a build environment for the target platform and architecture.

```
Usage: [VARIABLE...] build_dependencies.sh [-p platform] [-a architecture] [-q qemu_path] [-d] [-r]

  -p platform      Target platform. Default ios. [ios|ios_simulator|ios-tci|ios_simulator-tci|macos]
  -a architecture  Target architecture. Default arm64. [armv7|armv7s|arm64|i386|x86_64]
  -q qemu_path     Do not download QEMU, use qemu_path instead.
  -d, --download   Force re-download of source even if already downloaded.
  -r, --rebuild    Avoid cleaning build directory.

  VARIABLEs are:
    SDKVERSION     Target a specific SDK version.
    CHOST          Configure host, set if not deducable by ARCH.

    CFLAGS CPPFLAGS CXXFLAGS LDFLAGS
```

The build steps are summarized below:

1. It will attempt to detect if your build system has all the required tools before starting.
2. All source archives in [patches/sources](../patches/sources) are downloaded if not found. If the download is a Git repository, it is cloned and the right commit is checked out.
3. If found, the `.patch` file in [patches](../patches/) with the corresponding name is applied to each download.
4. Each dependency is configured, built, and installed to the sysroot directory.
5. Once all libraries are built, they are converted to a .framework. The id and library dependencies are patched to be relative to @rpath (using `install_name_tool`).

## Updating dependencies

### QEMU

The steps for updating QEMU is the most involved. UTM maintains a [fork][1] of QEMU which the updated QEMU version must be merged into. This will be the most time consuming part as the fork needs to build and run correctly outside of UTM.

UTM uses [QEMUKit](https://github.com/utmapp/QEMUKit#updating-interfaces) for its QMP and guest-agent interfaces. If those interfaces change, regenerate them in the QEMUKit checkout with `./generateQapi.sh /path/to/qemu`, using the new QEMU source tree. Update UTM's QEMUKit dependency to the revision containing the regenerated interfaces.

Regenerate [QEMUConstantGenerated.swift](../Configuration/QEMUConstantGenerated.swift) with [const-gen.py](../scripts/const-gen.py). Pass the directory containing the macOS `qemu-system-*-unsigned` executables to the script and redirect its output to the Swift file. If QEMU adds or removes a supported architecture, update the script's target list.

Update the QEMU archive URL in [patches/sources](../patches/sources). Keep any remaining source patch in [patches](../patches/) under the new archive basename with the `.patch` extension. If a release needs extra data files, the build script copies them from `patches/data/<archive-basename>/` when that directory exists.

### Others

The other dependencies are more straightforward. Take the latest release tarball and re-integrate the UTM patches if needed. The UTM [GitHub][2] will usually keep forks of projects it depends on with required patches. The UTM changes should be rebased off of the commit corresponding to the latest release of the project. Then `git format-patch` can be used to generate the patch file which will be applied to the release tarball.

[1]: https://github.com/utmapp/qemu
[2]: https://github.com/utmapp
