#!/usr/bin/env python3
"""Build a bundle-style metapackage (.mpkg) for a UTM guest kit, for Mac OS X 10.3 to 10.5.

Mac OS X 10.4 Tiger's Installer cannot open the flat packages pkgbuild and
productbuild make (10.5 and later); PackageMaker made bundle packages
instead, and PackageMaker no longer exists.  This writes the same bundles
by hand: a metapackage whose IFPkgFlagPackageList gives Installer its
"Custom Install" list (one checkbox per component, the kit's files as a
required item), each component a .pkg bundle with Info.plist, PkgInfo,
Archive.bom (mkbom), Archive.pax.gz (cpio, as PackageMaker's), a
Description.plist and, for the components, a postflight script that runs the
kit's own install script.  Leopard opens these too.

usage: make-installer-legacy.py SPEC.json KIT_DIR OUT.mpkg
SPEC.json is make-installer.py's format; "env" and "args" work the same.
"""
import gzip
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile


def run(*cmd, **kw):
    print("+", " ".join(cmd), flush=True)
    subprocess.run(cmd, check=True, **kw)


def shell_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


def write_plist(path, d):
    with open(path, "wb") as f:
        plistlib.dump(d, f, fmt=plistlib.FMT_XML, sort_keys=True)


def bundle(path, ident, version, title, description, root, location,
           restart=False, postflight=None):
    c = os.path.join(path, "Contents")
    r = os.path.join(c, "Resources")
    os.makedirs(os.path.join(r, "English.lproj"))
    major, _, minor = version.partition(".")
    write_plist(os.path.join(c, "Info.plist"), {
        "CFBundleIdentifier": ident,
        "CFBundleShortVersionString": version,
        "CFBundleGetInfoString": "%s %s" % (title, version),
        "IFMajorVersion": int(major or 1), "IFMinorVersion": int(minor or 0),
        "IFPkgFlagAllowBackRev": True,
        "IFPkgFlagAuthorizationAction": "RootAuthorization",
        "IFPkgFlagDefaultLocation": location,
        "IFPkgFlagFollowLinks": True,
        "IFPkgFlagInstallFat": False,
        "IFPkgFlagIsRequired": False,
        "IFPkgFlagOverwritePermissions": False,
        "IFPkgFlagRelocatable": False,
        "IFPkgFlagRestartAction": "RequiredRestart" if restart else "NoRestart",
        "IFPkgFlagRootVolumeOnly": True,
        "IFPkgFlagUpdateInstalledLanguages": False,
        "IFPkgFormatVersion": 0.10000000149011612,
    })
    open(os.path.join(c, "PkgInfo"), "w").write("pmkrpkg1")
    write_plist(os.path.join(r, "English.lproj", "Description.plist"), {
        "IFPkgDescriptionTitle": title,
        "IFPkgDescriptionDescription": description,
        "IFPkgDescriptionVersion": version,
    })
    open(os.path.join(r, "package_version"), "w").write(
        "major: %s\nminor: %s\n" % (major or 1, minor or 0))
    # Payload: a cpio archive (pax -x cpio, gzipped) and its bill of materials, owned by root.
    # Today's mkbom has no owner options: list the tree, set root:admin, build from the list.
    bom = os.path.join(c, "Archive.bom")
    run("mkbom", root, bom)
    listing = subprocess.run(["lsbom", bom], check=True, stdout=subprocess.PIPE,
                             text=True).stdout.splitlines()
    fixed = []
    for line in listing:
        f = line.split("\t")
        if len(f) >= 3:
            f[2] = "0/80"
        fixed.append("\t".join(f))
    lst = bom + ".txt"
    open(lst, "w").write("\n".join(fixed) + "\n")
    run("mkbom", "-i", lst, bom)
    os.remove(lst)
    cpio = subprocess.run(["pax", "-w", "-x", "cpio", "."], cwd=root, check=True,
                          stdout=subprocess.PIPE).stdout
    with gzip.open(os.path.join(c, "Archive.pax.gz"), "wb", 9) as f:
        f.write(cpio)
    if postflight:
        p = os.path.join(r, "postflight")
        open(p, "w").write(postflight)
        os.chmod(p, 0o755)


def main():
    spec_path, kit_dir, out = sys.argv[1:4]
    spec = json.load(open(spec_path))
    kit_path = "/Library/Application Support/UTM Guest Kit/%s" % spec["name"]
    ident = spec["identifier"]
    version = spec.get("version", "1.0")
    work = tempfile.mkdtemp(prefix="utm-kit-mpkg-")
    if os.path.exists(out):
        shutil.rmtree(out)
    pkgs = os.path.join(out, "Contents", "Packages")
    os.makedirs(pkgs)

    # The kit's files, root-owned in the archive where the runner allows it.
    root = os.path.join(work, "root")
    shutil.copytree(kit_dir, root, symlinks=True)
    for f in os.listdir(root):
        if f.endswith((".pkg", ".mpkg")):
            shutil.rmtree(os.path.join(root, f), ignore_errors=True)
    subprocess.run(["sudo", "-n", "chown", "-R", "0:80", root])
    bundle(os.path.join(pkgs, "UTMGuestKitFiles.pkg"), ident + ".files", version,
           "Guest tools files",
           "The guest tools' files, in %s, where the components below install from "
           "and where their install scripts stay for --uninstall." % kit_path,
           root, kit_path)

    empty = os.path.join(work, "empty")
    os.makedirs(empty)
    complist = [{"IFPkgFlagPackageLocation": "UTMGuestKitFiles.pkg",
                 "IFPkgFlagPackageSelection": "required"}]
    restart = False
    for c in spec["components"]:
        env = " ".join("%s=%s" % (k, shell_quote(v))
                       for k, v in sorted(c.get("env", {}).items()))
        post = ("#!/bin/sh\n"
                "# UTM guest kit installer: the %s component.\n"
                "# Runs the kit's own script, as double-clicking it would (already as root).\n"
                "KIT=%s\n"
                "UTM_KIT_PKG=1 %s /bin/sh \"$KIT/%s\" %s </dev/null\n"
                % (c["id"], shell_quote(kit_path), env, c["script"],
                   " ".join(c.get("args", []))))
        name = "UTMGuestKit-%s.pkg" % c["id"]
        bundle(os.path.join(pkgs, name), "%s.%s" % (ident, c["id"]), version,
               c["title"], c["description"], empty, kit_path,
               restart=c.get("restart", False), postflight=post)
        restart = restart or c.get("restart", False)
        complist.append({"IFPkgFlagPackageLocation": name,
                         "IFPkgFlagPackageSelection":
                             "selected" if c.get("selected", True) else "unselected"})

    # The metapackage.
    c = os.path.join(out, "Contents")
    r = os.path.join(c, "Resources")
    os.makedirs(os.path.join(r, "English.lproj"))
    major, _, minor = version.partition(".")
    write_plist(os.path.join(c, "Info.plist"), {
        "CFBundleIdentifier": ident,
        "CFBundleShortVersionString": version,
        "CFBundleGetInfoString": "%s %s" % (spec["title"], version),
        "IFMajorVersion": int(major or 1), "IFMinorVersion": int(minor or 0),
        "IFPkgFlagAuthorizationAction": "RootAuthorization",
        "IFPkgFlagComponentDirectory": "./Contents/Packages",
        "IFPkgFlagPackageList": complist,
        "IFPkgFlagRestartAction": "RequiredRestart" if restart else "NoRestart",
        "IFPkgFlagRootVolumeOnly": True,
        "IFPkgFormatVersion": 0.10000000149011612,
    })
    open(os.path.join(c, "PkgInfo"), "w").write("pmkrpkg1")
    write_plist(os.path.join(r, "English.lproj", "Description.plist"), {
        "IFPkgDescriptionTitle": spec["title"],
        "IFPkgDescriptionDescription": spec.get("os_message", ""),
        "IFPkgDescriptionVersion": version,
    })
    if spec.get("license"):
        shutil.copy(os.path.join(kit_dir, spec["license"]),
                    os.path.join(r, "English.lproj", "License.txt"))
    if spec.get("conclusion"):
        open(os.path.join(r, "English.lproj", "ReadMe.txt"), "w").write(spec["conclusion"] + "\n")

    # Check what Installer reads. Without IFPkgFlagPackageList it takes the metapackage for a
    # single package and fails with "could not extract files".
    meta = plistlib.load(open(os.path.join(out, "Contents", "Info.plist"), "rb"))
    sub = os.path.join(out, meta["IFPkgFlagComponentDirectory"])
    listed = [x["IFPkgFlagPackageLocation"] for x in meta["IFPkgFlagPackageList"]]
    assert sorted(listed) == sorted(os.listdir(sub)), listed
    for p in [out] + [os.path.join(pkgs, x) for x in os.listdir(pkgs)]:
        plistlib.load(open(os.path.join(p, "Contents", "Info.plist"), "rb"))
    for x in os.listdir(pkgs):
        if x != "UTMGuestKitFiles.pkg":
            assert os.access(os.path.join(pkgs, x, "Contents/Resources/postflight"), os.X_OK), x
        subprocess.run(["lsbom", "-s", os.path.join(pkgs, x, "Contents/Archive.bom")],
                       check=True, stdout=subprocess.DEVNULL)
    print("installer OK:", out, "(%d components)" % len(spec["components"]))
    shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
