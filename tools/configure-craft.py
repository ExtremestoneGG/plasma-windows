# SPDX-License-Identifier: GPL-2.0-only
"""Reconstruct the historical Windows recipes in a dedicated Craft checkout."""
import ast
import json
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = json.loads((ROOT / "upstream-versions.json").read_text(encoding="utf-8"))["components"]
BASE = Path(sys.argv[1]).resolve()
MAP = {
    "kconfig":"kde/frameworks/tier1/kconfig",
    "kcoreaddons":"kde/frameworks/tier1/kcoreaddons",
    "kwindowsystem":"kde/frameworks/tier1/kwindowsystem",
    "kauth":"kde/frameworks/tier2/kauth",
    "kded":"kde/frameworks/tier3/kded",
    "kiconthemes":"kde/frameworks/tier3/kiconthemes",
    "kio":"kde/frameworks/tier3/kio",
    "krunner":"kde/frameworks/tier3/krunner",
    "qtbase":"libs/qt6/qtbase",
    **{n:"kde/plasma/"+n for n in ("libplasma","plasma-activities-stats","plasma-workspace","plasma-desktop","plasma5support","kactivitymanagerd")},
}
PIN = "61e2618c29fa27f5ce76f7b1d14907462ef6d272"
MARK = "# BEGIN PLASMA WINDOWS FORK OVERLAY"
if not (BASE / "kde/plasma/version.ini").is_file():
    raise SystemExit("Craft blueprint root not found")
# Resolve exact historical recipe paths rather than relying on current names.
index = {}
for p in BASE.rglob("*.py"):
    if p.parent.name == p.stem:
        index.setdefault(p.stem, []).append(p.parent.relative_to(BASE).as_posix())
def resolve(name):
    if name in MAP:
        return MAP[name]
    hits = index.get(name, [])
    if name.startswith("qt"):
        preferred = "libs/qt6/" + name
        if preferred in hits:
            return preferred
    if len(hits) != 1:
        raise RuntimeError(f"Ambiguous/missing dependency {name}: {hits}")
    return hits[0]

def set_ini(path, key, val):
    s = path.read_text(encoding="utf-8")
    s, count = re.subn(r"(?m)^" + re.escape(key) + r"\s*=.*$", key + " = " + val, s)
    if count != 1:
        raise RuntimeError(f"Expected one {key} in {path}, got {count}")
    path.write_text(s, encoding="utf-8")

for rel, version in (("kde/plasma","6.7.4"),("kde/frameworks","6.28.0"),("libs/qt6","6.11.1")):
    ini = BASE / rel / "version.ini"
    set_ini(ini, "defaulttarget", version)
    if rel == "kde/plasma":
        set_ini(ini, "tarballs", version)

# Add missing Craft recipes from the real upstream CMake dependency inventory.
KF_WORKSPACE = "karchive kauth kcoreaddons kcrash kdbusaddons kdeclarative kglobalaccel kguiaddons kholidays ki18n kiconthemes kidletime kitemmodels kcmutils kded kio knewstuff knotifications kpackage kparts prison krunner kstatusnotifieritem ksvg ktexteditor ktextwidgets kwallet kcolorscheme kconfig kconfigwidgets kservice kwindowsystem kwidgetsaddons".split()
QT_WORKSPACE = "qtbase qtdeclarative qtlocation qtpositioning qtshadertools qtsvg".split()
KF_DESKTOP = "kauth kcrash kconfig ki18n kcmutils knewstuff kio knotifications knotifyconfig attica krunner kglobalaccel kcoreaddons kguiaddons kdbusaddons kwidgetsaddons kcodecs sonnet kpackage kiconthemes kxmlgui ksvg kitemmodels kded".split()
DEPS = {
    "plasma5support": "qtbase qtdeclarative kconfig kcoreaddons kguiaddons ki18n knotifications solid kservice kidletime kio kunitconversion kholidays plasma-activities".split(),
    "plasma-desktop": "qtbase qtdeclarative qt5compat qtshadertools qtsvg plasma-workspace plasma5support libplasma plasma-activities plasma-activities-stats".split()+KF_DESKTOP,
    "kactivitymanagerd": "qtbase kdbusaddons ki18n kcrash kio".split(),
}
EXTRA = {"plasma-workspace": KF_WORKSPACE+QT_WORKSPACE+"qcoro plasma-activities plasma-activities-stats libplasma dbus".split()}
# KWin is NOT built; the separate interface installation stage supplies its XML.
REMOVE = {"plasma-workspace": {"kde/plasma/kwin"}}
for name, rel in MAP.items():
    spec = MANIFEST[name]
    folder = BASE / rel
    folder.mkdir(parents=True, exist_ok=True)
    recipe = folder / (name+".py")
    if not recipe.exists():
        if name not in DEPS:
            raise RuntimeError("Unexpected missing existing recipe: "+str(recipe))
        deps = {resolve(d):None for d in DEPS[name]}
        original = (
            "import info\nfrom Blueprints.CraftPackageObject import CraftPackageObject\n\n"
            "class subinfo(info.infoclass):\n"
            "    def setTargets(self):\n        self.versionInfo.setDefaultValues()\n"
            "    def setDependencies(self):\n        self.buildDependencies['virtual/base'] = None\n"
            "        self.buildDependencies['kde/frameworks/extra-cmake-modules'] = None\n"
            f"        self.runtimeDependencies.update({deps!r})\n\n"
            "class Package(CraftPackageObject.get('kde/plasma').pattern):\n"
            "    def __init__(self, **kwargs):\n        super().__init__(**kwargs)\n"
        )
    else:
        original = recipe.read_text(encoding="utf-8").split(MARK)[0].rstrip()+"\n"
    version = spec["version"]
    for patch in spec["patches"]:
        source = ROOT / "patches" / name / patch
        if not source.is_file():
            raise RuntimeError("Missing patch: "+str(source))
        # Normalize only patch path headers for GNU patch; never edit hunks.
        data = source.read_text(encoding="utf-8-sig")
        lines = data.splitlines(keepends=True)
        for i, line in enumerate(lines):
            if line.startswith(("--- ","+++ ","diff --git ")):
                lines[i] = line.replace("a/\\","a/").replace("b/\\","b/").replace("//","/")
        (folder / patch).write_text("".join(lines),encoding="utf-8",newline="\n")
    additions = [resolve(d) for d in EXTRA.get(name, [])]
    args = ["-DBUILD_TESTING=OFF","-DKF_IGNORE_PLATFORM_CHECK=ON"]
    if name in ("libplasma","plasma-workspace","plasma-desktop","plasma5support"):
        args += ["-DWITH_X11=OFF","-DWITH_WAYLAND=OFF"]
    if name == "plasma-workspace":
        args += ["-DWITH_X11_SESSION=OFF","-DINSTALL_SDDM_WAYLAND_SESSION=OFF"]
    if name == "plasma-desktop":
        args += ["-DBUILD_DOC=OFF","-DBUILD_KCM_TABLET=OFF","-DBUILD_KCM_TOUCHPAD_X11=OFF"]
    if name == "kactivitymanagerd":
        args += ["-DBUILD_KAMD_SQLITE_PLUGIN=OFF"]
    overlay = f'''
{MARK}
from CraftCore import CraftCore as _ForkCraftCore
from Utils.CraftHash import HashAlgorithm as _ForkHashAlgorithm
_ForkOriginalInfo = subinfo
class subinfo(_ForkOriginalInfo):
    def registerOptions(self):
        super().registerOptions()
        self.parent.package.categoryInfo.platforms |= _ForkCraftCore.compiler.Platforms.Windows
    def setTargets(self):
        super().setTargets()
        v = {version!r}
        if v not in self.targets:
            raise RuntimeError("Pinned source target missing: " + v)
        self.defaultTarget = v
        self.targetDigests[v] = ([{spec["sha256"]!r}], _ForkHashAlgorithm.SHA256)
        self.targetDigestUrls.pop(v, None)
        patches = self.patchToApply.get(v, [])
        if isinstance(patches, tuple):
            patches = [patches]
        self.patchToApply[v] = list(patches) + {[(p,1) for p in spec["patches"]]!r}
        self.patchLevel[v] = int(self.patchLevel.get(v, 0)) + 100
        self.options.package.disableBinaryCache = True
    def setDependencies(self):
        super().setDependencies()
        for key in {sorted(REMOVE.get(name,set()))!r}:
            self.runtimeDependencies.pop(key,None)
            self.buildDependencies.pop(key,None)
        for key in {additions!r}:
            self.runtimeDependencies[key] = None

_ForkOriginalPackage = Package
class Package(_ForkOriginalPackage):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
        self.subinfo.options.configure.args += {args!r}
# END PLASMA WINDOWS FORK OVERLAY
'''
    result = original + overlay
    ast.parse(result,filename=str(recipe))
    recipe.write_text(result, encoding="utf-8",newline="\n")
    print("Configured",rel,version)
print("Recipe overlay prepared; actual builds are still required.")
