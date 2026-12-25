#!/usr/bin/env python3
"""Build a Mac OS X installer package (.pkg) for a UTM guest kit.

The package shows Installer's "Custom Install" list: one checkbox per kit
component, as Apple's own multi-part installers do.  It installs the kit's
files under /Library/Application Support/UTM Guest Kit/<name>/ and runs, for
each chosen component, the kit's own install script from there, so a
component installs exactly as its Install*.command does by hand (same steps,
same log in /Library/Logs).  The scripts keep their --uninstall.

Flat product archive (pkgbuild + productbuild): Mac OS X 10.5 and later.

usage: make-installer.py SPEC.json KIT_DIR OUT.pkg

SPEC.json:
  {"name": "Intel", "title": "UTM Guest Tools", "identifier": "com.utmapp.guest-kit.intel",
   "version": "1.0", "min_os": "10.5", "max_os": "10.13.99",
   "os_message": "This kit is for Mac OS X 10.5 to 10.13 on Intel.",
   "license": "LICENSE-VirtualIntelMac.txt",          (optional, a file in KIT_DIR)
   "components": [
     {"id": "graphics", "title": "...", "description": "...",
      "script": "Install.command", "env": {"UTM_KIT_NO_TZ": "1"},
      "selected": true, "restart": true}, ...]}
Components run in the order listed.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from xml.sax.saxutils import escape, quoteattr


def run(*cmd):
    print("+", " ".join(cmd), flush=True)
    subprocess.run(cmd, check=True)


def postinstall(kit_path, comp):
    env = " ".join("%s=%s" % (k, shell_quote(v)) for k, v in
                   sorted(comp.get("env", {}).items()))
    args = " ".join(comp.get("args", []))
    return (
        "#!/bin/sh\n"
        "# UTM guest kit installer: the %s component.\n"
        "# Runs the kit's own script, as double-clicking it would (already as root).\n"
        "KIT=%s\n"
        "UTM_KIT_PKG=1 %s /bin/sh \"$KIT/%s\" %s </dev/null\n"
        % (comp["id"], shell_quote(kit_path), env, comp["script"], args))


def shell_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


def main():
    spec_path, kit_dir, out = sys.argv[1:4]
    spec = json.load(open(spec_path))
    kit_path = "/Library/Application Support/UTM Guest Kit/%s" % spec["name"]
    ident = spec["identifier"]
    version = spec.get("version", "1.0")
    work = tempfile.mkdtemp(prefix="utm-kit-pkg-")
    pkgs = os.path.join(work, "pkgs")
    os.makedirs(pkgs)

    # The kit's files: one hidden component every choice pulls in.
    root = os.path.join(work, "root")
    shutil.copytree(kit_dir, root, symlinks=True)
    for f in os.listdir(root):
        if f.endswith(".pkg"):
            shutil.rmtree(os.path.join(root, f), ignore_errors=True)
    run("pkgbuild", "--root", root, "--identifier", ident + ".files",
        "--version", version, "--install-location", kit_path,
        os.path.join(pkgs, "files.pkg"))

    # One script-only package per component.
    for c in spec["components"]:
        sd = os.path.join(work, "scripts-" + c["id"])
        os.makedirs(sd)
        p = os.path.join(sd, "postinstall")
        open(p, "w").write(postinstall(kit_path, c))
        os.chmod(p, 0o755)
        run("pkgbuild", "--nopayload", "--scripts", sd,
            "--identifier", "%s.%s" % (ident, c["id"]), "--version", version,
            os.path.join(pkgs, c["id"] + ".pkg"))

    res = os.path.join(work, "resources")
    os.makedirs(res)
    lic = ""
    if spec.get("license"):
        shutil.copy(os.path.join(kit_dir, spec["license"]),
                    os.path.join(res, "License.txt"))
        lic = '  <license file="License.txt"/>\n'
    if spec.get("conclusion"):
        open(os.path.join(res, "Conclusion.txt"), "w").write(spec["conclusion"] + "\n")
        lic += '  <conclusion file="Conclusion.txt"/>\n'
    if spec.get("readme"):
        shutil.copy(os.path.join(kit_dir, spec["readme"]),
                    os.path.join(res, "ReadMe.txt"))
        lic += '  <readme file="ReadMe.txt"/>\n'

    lines = []
    choices = []
    refs = ['  <pkg-ref id="%s.files" version="%s" onConclusion="none">files.pkg</pkg-ref>'
            % (ident, version)]
    for c in spec["components"]:
        cid = c["id"]
        lines.append('    <line choice="%s"/>' % cid)
        sel = "true" if c.get("selected", True) else "false"
        extra = ""
        if c.get("min_os"):
            # greyed out (and not installed) on an older system, as Apple's installers do
            ok = ("system.compareVersions(system.version.ProductVersion, %s) &gt;= 0"
                  % quoteattr(c["min_os"]).replace('"', "'"))
            extra = ' enabled="%s"' % ok
            sel = "%s &amp;&amp; %s" % (sel, ok)
        choices.append(
            '  <choice id="%s" title=%s description=%s start_selected="%s"%s>\n'
            '    <pkg-ref id="%s.files"/>\n'
            '    <pkg-ref id="%s.%s"/>\n'
            '  </choice>'
            % (cid, quoteattr(c["title"]), quoteattr(c["description"]),
               sel, extra, ident, ident, cid))
        refs.append('  <pkg-ref id="%s.%s" version="%s" onConclusion="%s">%s.pkg</pkg-ref>'
                    % (ident, cid, version,
                       "RequireRestart" if c.get("restart") else "none", cid))

    dist = """<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="1">
  <title>%(title)s</title>
%(lic)s  <options customize="always" allow-external-scripts="no" rootVolumeOnly="true"/>
  <installation-check script="osCheck()"/>
  <script>
function osCheck() {
  var v = system.version.ProductVersion;
  if (system.compareVersions(v, %(min)s) &lt; 0 || system.compareVersions(v, %(max)s) &gt; 0) {
    my.result.type = 'Fatal';
    my.result.title = %(title_js)s;
    my.result.message = %(msg)s;
    return false;
  }
  return true;
}
  </script>
  <choices-outline>
%(lines)s
  </choices-outline>
%(choices)s
%(refs)s
</installer-gui-script>
""" % {"title": escape(spec["title"]), "lic": lic,
       "min": json.dumps(spec["min_os"]), "max": json.dumps(spec["max_os"]),
       "title_js": json.dumps(spec["title"]), "msg": json.dumps(spec["os_message"]),
       "lines": "\n".join(lines), "choices": "\n".join(choices),
       "refs": "\n".join(refs)}
    dpath = os.path.join(work, "Distribution.xml")
    open(dpath, "w").write(dist)
    run("productbuild", "--distribution", dpath, "--package-path", pkgs,
        "--resources", res, out)
    # Check: the product lists every choice and the scripts it will run.
    exp = os.path.join(work, "expanded")
    run("pkgutil", "--expand", out, exp)
    d = open(os.path.join(exp, "Distribution")).read()
    for c in spec["components"]:
        assert 'choice id="%s"' % c["id"] in d, c["id"]
        assert os.path.exists(os.path.join(exp, c["id"] + ".pkg", "Scripts")), c["id"]
    print("installer OK:", out, "(%d components)" % len(spec["components"]))
    shutil.rmtree(work)


if __name__ == "__main__":
    main()
