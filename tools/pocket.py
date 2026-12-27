#!/usr/bin/env python3
"""Pocket hub tooling: sync module repositories, generate the Xcode project glue,
find the iPhone, track signing expiry and scaffold new modules.

Standard library only. Normally called through the Makefile:
    make weekly        # sync from GitHub, build, install on the iPhone
    make local         # same, but from local working copies
    make new-module ID=habits NAME="Звички"
"""
from __future__ import annotations

import argparse
import hashlib
import datetime as dt
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APPS_FILE = ROOT / "apps.json"
APPS_LOCAL_FILE = ROOT / "apps.local.json"
MODULES_DIR = ROOT / ".modules"
LOCK_FILE = MODULES_DIR / "lock.json"
GENERATED_SPEC = ROOT / "Generated" / "modules.yml"
GENERATED_SWIFT = ROOT / "App" / "Generated" / "ModuleRegistry.swift"
# Widget extension built from the modules that declare "widgets" in pocket-module.json.
GENERATED_WIDGETS = ROOT / "Generated" / "Widgets"
WIDGETS_TARGET = "PocketWidgets"
# The hub app icon is generated from the embedded modules' icons (see cmd_icon).
GENERATED_ICONS = ROOT / "Generated" / "Icon.xcassets"
ICON_SCRIPT = ROOT / "tools" / "make-icon.swift"
HUB_ICON_DEFAULT_MAX = 9
# Icon of a module that declares none in pocket-module.json (same as the module template).
DEFAULT_MODULE_ICON = {"symbol": "sparkles", "color": "#5856D6"}
LAST_INSTALL = ROOT / "build" / "last-install.json"
TEMPLATE_DIR = ROOT / "Templates" / "Module"

KIT_DIR_NAME = "pocket-kit"  # modules reference the kit as ../pocket-kit
HUB_TARGET = "Pocket"
RESERVED_IDS = {"pocket-hub", "hub", "kit"}
ID_PATTERN = re.compile(r"^[a-z][a-z0-9-]{1,30}$")
LAUNCH_AGENT_LABEL = "pocket.signing-reminder"

# Permission (pocket-module.json) -> Info.plist keys with the Ukrainian (development
# region) text. Translations live in App/Resources/*.lproj/InfoPlist.strings.
PERMISSION_PLIST: dict[str, dict[str, str]] = {
    "notifications": {},
    "camera": {"NSCameraUsageDescription": "Камера потрібна застосункам Pocket, які знімають фото чи відео."},
    "microphone": {"NSMicrophoneUsageDescription": "Мікрофон потрібен застосункам Pocket, які записують звук."},
    "photos": {"NSPhotoLibraryUsageDescription": "Доступ до фото потрібен застосункам Pocket, які працюють з твоїми зображеннями."},
    "photosAdd": {"NSPhotoLibraryAddUsageDescription": "Pocket зберігає створені застосунками зображення у Фото."},
    "location": {"NSLocationWhenInUseUsageDescription": "Геопозиція потрібна застосункам Pocket, які працюють з місцем, де ти є."},
    "contacts": {"NSContactsUsageDescription": "Контакти потрібні застосункам Pocket, які працюють з людьми з твого списку."},
    "calendar": {"NSCalendarsFullAccessUsageDescription": "Календар потрібен застосункам Pocket, які читають чи створюють події."},
    "reminders": {"NSRemindersFullAccessUsageDescription": "Нагадування потрібні застосункам Pocket, які з ними працюють."},
    "motion": {"NSMotionUsageDescription": "Дані руху потрібні застосункам Pocket, які рахують активність."},
    "health": {
        "NSHealthShareUsageDescription": "Дані здоров'я потрібні застосункам Pocket, які їх аналізують.",
        "NSHealthUpdateUsageDescription": "Застосунки Pocket записують дані в Здоров'я.",
    },
    "speech": {"NSSpeechRecognitionUsageDescription": "Розпізнавання мовлення потрібне застосункам Pocket з голосовим вводом."},
    "faceID": {"NSFaceIDUsageDescription": "Face ID захищає приватні дані в застосунках Pocket."},
    "bluetooth": {"NSBluetoothAlwaysUsageDescription": "Bluetooth потрібен застосункам Pocket, які працюють з пристроями поруч."},
    "localNetwork": {"NSLocalNetworkUsageDescription": "Локальна мережа потрібна застосункам Pocket, які керують пристроями вдома."},
    "mediaLibrary": {"NSAppleMusicUsageDescription": "Медіатека потрібна застосункам Pocket, які відтворюють твою музику."},
}


# Background modes a module may request in pocket-module.json ("backgroundModes").
BACKGROUND_MODES = {"audio"}


# ---------------------------------------------------------------- helpers

class PocketError(Exception):
    pass


def info(message: str) -> None:
    print(f"\033[1;33m▸\033[0m {message}", flush=True)


def warn(message: str) -> None:
    print(f"\033[1;31m!\033[0m {message}", file=sys.stderr, flush=True)


def run(cmd: list[str], cwd: Path | None = None, check: bool = True, capture: bool = True) -> str:
    result = subprocess.run(cmd, cwd=cwd, text=True, capture_output=capture)
    if check and result.returncode != 0:
        detail = (result.stderr or result.stdout or "").strip() if capture else ""
        raise PocketError(f"{' '.join(cmd)} failed ({result.returncode})\n{detail}")
    return (result.stdout or "").strip() if capture else ""


def load_json(path: Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise PocketError(f"{path.relative_to(ROOT) if path.is_relative_to(ROOT) else path} not found")
    except json.JSONDecodeError as error:
        raise PocketError(f"{path}: invalid JSON: {error}")


def write_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def repo_dir_name(repo: str) -> str:
    name = repo.rstrip("/").rsplit("/", 1)[-1]
    return name[:-4] if name.endswith(".git") else name


def now_iso() -> str:
    return dt.datetime.now().astimezone().replace(microsecond=0).isoformat()


# ---------------------------------------------------------------- sync

def load_config() -> tuple[dict, list[dict], set[str]]:
    config = load_json(APPS_FILE)
    kit = config.get("kit") or {}
    apps = [app for app in config.get("apps", []) if app.get("enabled", True)]
    local_ids: set[str] = set()
    if APPS_LOCAL_FILE.exists():
        local_ids = set(load_json(APPS_LOCAL_FILE).get("local", []))
    seen: set[str] = set()
    for app in apps:
        app_id = app.get("id", "")
        if not ID_PATTERN.match(app_id) or app_id in RESERVED_IDS:
            raise PocketError(f"apps.json: invalid module id '{app_id}' (lowercase letters, digits, '-'; not {sorted(RESERVED_IDS)})")
        if app_id in seen:
            raise PocketError(f"apps.json: duplicate module id '{app_id}'")
        if not app.get("repo"):
            raise PocketError(f"apps.json: module '{app_id}' has no repo")
        seen.add(app_id)
    if not kit.get("repo"):
        raise PocketError("apps.json: kit.repo is missing")
    return kit, apps, local_ids


def sync_from_git(entry: dict, dest: Path) -> dict:
    repo, ref = entry["repo"], entry.get("ref", "main")
    if dest.exists() and not (dest / ".git").exists():
        shutil.rmtree(dest)  # previous local copy
    fresh = not dest.exists()
    if fresh:
        info(f"clone {repo}")
        run(["git", "clone", "--quiet", repo, str(dest)])
    else:
        run(["git", "remote", "set-url", "origin", repo], cwd=dest)
    run(["git", "fetch", "--quiet", "--tags", "--force", "origin"], cwd=dest)
    previous = "" if fresh else run(["git", "rev-parse", "HEAD"], cwd=dest, check=False)
    target = None
    for candidate in (f"origin/{ref}", f"refs/tags/{ref}", ref):
        if run(["git", "rev-parse", "--verify", "--quiet", f"{candidate}^{{commit}}"], cwd=dest, check=False):
            target = candidate
            break
    if target is None:
        raise PocketError(f"{repo}: ref '{ref}' not found")
    run(["git", "checkout", "--quiet", "--force", "--detach", target], cwd=dest)
    run(["git", "clean", "-fdxq"], cwd=dest)
    commit = run(["git", "rev-parse", "--short", "HEAD"], cwd=dest)
    date = run(["git", "log", "-1", "--format=%cs"], cwd=dest)
    full = run(["git", "rev-parse", "HEAD"], cwd=dest)
    if fresh:
        print(f"    new at {commit} ({date})")
    elif previous != full:
        log = run(["git", "log", "--oneline", "--no-decorate", "-n", "15", f"{previous}..{full}"], cwd=dest, check=False)
        for line in log.splitlines():
            print(f"    + {line}")
    elif previous == full:
        print("    (no changes)")
    return {"repo": repo, "ref": ref, "commit": commit, "date": date, "mode": "git"}


def sync_from_local(entry: dict, source: Path, dest: Path) -> dict:
    info(f"copy {source}")
    if dest.exists():
        shutil.rmtree(dest)
    ignore = shutil.ignore_patterns(".git", ".build", ".swiftpm", "build", "*.xcodeproj", "DerivedData", ".DS_Store")
    shutil.copytree(source, dest, ignore=ignore)
    commit = run(["git", "rev-parse", "--short", "HEAD"], cwd=source, check=False) or "none"
    dirty = bool(run(["git", "status", "--porcelain"], cwd=source, check=False))
    return {
        "repo": entry["repo"],
        "ref": entry.get("ref", "main"),
        "commit": f"{commit}+local{'*' if dirty else ''}",
        "date": dt.date.today().isoformat(),
        "mode": "local",
    }


def sync_entry(entry: dict, dest: Path, use_local: bool) -> dict:
    local_path = entry.get("localPath")
    source = (ROOT / local_path).resolve() if local_path else None
    if use_local:
        if source and source.exists():
            return sync_from_local(entry, source, dest)
        warn(f"{entry.get('id', dest.name)}: local copy {local_path} not found, using git")
    return sync_from_git(entry, dest)


def read_module_manifest(directory: Path, expected_id: str, contract: int) -> dict:
    manifest = load_json(directory / "pocket-module.json")
    module_id = manifest.get("id")
    if module_id != expected_id:
        raise PocketError(f"{directory.name}: pocket-module.json id '{module_id}' != apps.json id '{expected_id}'")
    if manifest.get("contract") != contract:
        raise PocketError(
            f"{directory.name}: written for contract {manifest.get('contract')}, pocket-kit provides {contract}. "
            "Update the module (or pin an older kit ref in apps.json)."
        )
    for key in ("product", "entry"):
        if not re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", manifest.get(key, "")):
            raise PocketError(f"{directory.name}: pocket-module.json '{key}' must be a Swift identifier")
    for doc in manifest.get("documentTypes", []):
        if not (isinstance(doc, dict) and doc.get("identifier") and doc.get("name") and doc.get("extensions")):
            raise PocketError(f"{directory.name}: each documentTypes entry needs identifier, name and extensions")
        if not all(re.match(r"^[a-z0-9]+$", e) for e in doc["extensions"]):
            raise PocketError(f"{directory.name}: document extensions must be lowercase letters/digits without a dot")
    icon = manifest.get("icon")
    if icon is not None:
        if not isinstance(icon, dict) or not (("image" in icon) ^ ("symbol" in icon)):
            raise PocketError(f'{directory.name}: "icon" must be {{"image": "<path>"}} or {{"symbol": "<SF Symbol>", "color": "#RRGGBB"}}')
        if "image" in icon and not (directory / icon["image"]).is_file():
            raise PocketError(f"{directory.name}: icon image {icon['image']} not found")
        if "color" in icon and not re.match(r"^#[0-9A-Fa-f]{6}$", icon["color"]):
            raise PocketError(f"{directory.name}: icon color must look like #RRGGBB")
    widgets = manifest.get("widgets")
    if widgets is not None:
        if not isinstance(widgets, dict):
            raise PocketError(f'{directory.name}: "widgets" must be {{"product": "<library>", "entry": "<type>"}}')
        for key in ("product", "entry"):
            if not re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", widgets.get(key, "")):
                raise PocketError(f"{directory.name}: widgets.{key} must be a Swift identifier")
    unknown = [p for p in manifest.get("permissions", []) if p not in PERMISSION_PLIST]
    if unknown:
        raise PocketError(f"{directory.name}: unknown permissions {unknown}; allowed: {sorted(PERMISSION_PLIST)}")
    package = (directory / "Package.swift").read_text(encoding="utf-8")
    if f'"../{KIT_DIR_NAME}"' not in package:
        warn(f"{directory.name}: Package.swift should depend on pocket-kit via path \"../{KIT_DIR_NAME}\"")
    return manifest


def read_app_shortcuts(directory: Path, manifest: dict) -> str | None:
    """Siri phrases of a module: iOS reads AppShortcutsProvider only from the app target,
    so the hub inlines every module's `AppShortcut(...)` expressions into one provider."""
    relative = manifest.get("appShortcuts")
    if not relative:
        return None
    path = (directory / relative).resolve()
    if directory.resolve() not in path.parents or not path.is_file():
        raise PocketError(f"{manifest['id']}: appShortcuts file '{relative}' not found in the module")
    return path.read_text(encoding="utf-8")


def cmd_sync(args: argparse.Namespace) -> None:
    kit, apps, local_ids = load_config()
    MODULES_DIR.mkdir(exist_ok=True)

    if args.pull_hub:
        pull_hub()

    info(f"kit → .modules/{KIT_DIR_NAME}")
    kit_source = sync_entry(kit | {"id": "kit"}, MODULES_DIR / KIT_DIR_NAME, args.local or "kit" in local_ids)
    contract = int((MODULES_DIR / KIT_DIR_NAME / "CONTRACT_VERSION").read_text().strip())

    modules = []
    products: dict[str, str] = {}
    for app in apps:
        directory = MODULES_DIR / repo_dir_name(app["repo"])
        if directory.name == KIT_DIR_NAME:
            raise PocketError(f"{app['id']}: repository name '{KIT_DIR_NAME}' is reserved")
        info(f"{app['id']} → .modules/{directory.name}")
        source = sync_entry(app, directory, args.local or app["id"] in local_ids)
        manifest = read_module_manifest(directory, app["id"], contract)
        if manifest["product"] in products:
            raise PocketError(f"product '{manifest['product']}' is used by both {products[manifest['product']]} and {app['id']}")
        products[manifest["product"]] = app["id"]
        modules.append({
            "id": app["id"],
            "directory": directory.name,
            "product": manifest["product"],
            "entry": manifest["entry"],
            "permissions": manifest.get("permissions", []),
            "documentTypes": manifest.get("documentTypes", []),
            "icon": manifest.get("icon"),
            "widgets": manifest.get("widgets"),
            "intents": manifest.get("intents"),
            "backgroundModes": manifest.get("backgroundModes", []),
            "appShortcuts": read_app_shortcuts(directory, manifest),
            **source,
        })

    keep = {KIT_DIR_NAME, *(m["directory"] for m in modules), LOCK_FILE.name}
    for stale in MODULES_DIR.iterdir():
        if stale.name not in keep:
            info(f"remove stale .modules/{stale.name}")
            shutil.rmtree(stale) if stale.is_dir() else stale.unlink()

    write_json(LOCK_FILE, {"syncedAt": now_iso(), "contract": contract, "kit": kit_source, "modules": modules})
    info(f"synced {len(modules)} module(s), contract v{contract}")


def pull_hub() -> None:
    if run(["git", "status", "--porcelain", "--untracked-files=no"], cwd=ROOT, check=False):
        warn("hub has uncommitted changes, skipping git pull of the hub itself")
        return
    if not run(["git", "rev-parse", "--abbrev-ref", "@{upstream}"], cwd=ROOT, check=False):
        return
    info("pull hub")
    try:
        run(["git", "pull", "--ff-only", "--quiet"], cwd=ROOT)
    except PocketError as error:
        warn(f"hub pull failed, continuing with the current version: {error}")


# ---------------------------------------------------------------- generate

def swift_string(value: str) -> str:
    return json.dumps(value, ensure_ascii=False)


def cmd_generate(_: argparse.Namespace) -> None:
    if not LOCK_FILE.exists():
        raise PocketError("no .modules/lock.json yet: run `make sync` (or `make weekly`) first")
    lock = load_json(LOCK_FILE)
    modules = lock["modules"]

    plist: dict = {}
    for module in modules:
        for permission in module["permissions"]:
            plist.update(PERMISSION_PLIST[permission])

    # project.yml already declares "fetch"; XcodeGen appends these extra modes (e.g. "audio") to it.
    modes: list[str] = []
    for module in modules:
        for mode in module.get("backgroundModes", []):
            if mode not in BACKGROUND_MODES:
                raise PocketError(f"{module['id']}: unknown background mode '{mode}'; allowed: {sorted(BACKGROUND_MODES)}")
            if mode not in modes:
                modes.append(mode)
    if modes:
        plist["UIBackgroundModes"] = modes

    # Files a module opens (e.g. shared archives): the hub declares the types and
    # routes opened files to the module by extension (ModuleContext.onOpenFile).
    seen_extensions: dict[str, str] = {}
    document_types, exported_types = [], []
    for module in modules:
        for doc in module.get("documentTypes", []):
            for extension in doc["extensions"]:
                if extension in seen_extensions:
                    raise PocketError(f".{extension} is claimed by both {seen_extensions[extension]} and {module['id']}")
                seen_extensions[extension] = module["id"]
            document_types.append({
                "CFBundleTypeName": doc["name"],
                "CFBundleTypeRole": "Editor",
                "LSHandlerRank": "Owner",
                "LSItemContentTypes": [doc["identifier"]],
            })
            exported_types.append({
                "UTTypeIdentifier": doc["identifier"],
                "UTTypeDescription": doc["name"],
                "UTTypeConformsTo": ["public.data"],
                "UTTypeTagSpecification": {"public.filename-extension": doc["extensions"]},
            })
    if document_types:
        plist["CFBundleDocumentTypes"] = document_types
        plist["UTExportedTypeDeclarations"] = exported_types
        plist["LSSupportsOpeningDocumentsInPlace"] = False

    spec = {
        "packages": {m["directory"]: {"path": f".modules/{m['directory']}"} for m in modules},
        "targets": {HUB_TARGET: {
            "sources": [{"path": str(GENERATED_ICONS.relative_to(ROOT))}],
            "dependencies": [{"package": m["directory"], "product": m["product"]} for m in modules],
            "info": {"properties": plist},
        }},
    }
    add_widget_extension(spec, modules)
    GENERATED_SPEC.parent.mkdir(parents=True, exist_ok=True)
    GENERATED_SPEC.write_text(
        "# Generated by tools/pocket.py generate from .modules/lock.json. Do not edit.\n"
        + json.dumps(spec, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    modes = {m["mode"] for m in modules} | {lock["kit"]["mode"]}
    sync_mode = modes.pop() if len(modes) == 1 else "mixed"
    imports = "".join(f"import {m['product']}\n" for m in modules)
    registrations = "".join(
        "            ModuleRegistration(\n"
        f"                {m['product']}.{m['entry']}.self,\n"
        f"                id: {swift_string(m['id'])},\n"
        f"                permissions: [{', '.join('.' + p for p in m['permissions'])}],\n"
        f"                fileExtensions: [{', '.join(swift_string(e) for d in m.get('documentTypes', []) for e in d['extensions'])}],\n"
        f"                source: ModuleSource(repo: {swift_string(m['repo'])}, ref: {swift_string(m['ref'])}, "
        f"commit: {swift_string(m['commit'])}, date: {swift_string(m['date'])})\n"
        "            ),\n"
        for m in modules
    )
    # App Intents defined in module packages: the app target has to list their packages.
    intents = ", ".join(f"{m['product']}.{m['intents']}.self" for m in modules if m.get("intents"))
    intents_package = (
        "\n/// Registers the App Intents of the modules (Siri, Shortcuts).\n"
        "struct PocketAppIntents: AppIntentsPackage {\n"
        f"    static var includedPackages: [any AppIntentsPackage.Type] {{ [{intents}] }}\n"
        "}\n"
    ) if intents else ""
    # Siri phrases: one provider in the app, built from the modules' fragments (max 10 in all).
    fragments = "".join(
        f"        // {m['id']}\n" + "".join(f"        {line}".rstrip() + "\n" for line in m["appShortcuts"].strip().splitlines())
        for m in modules if m.get("appShortcuts")
    )
    shortcuts = (
        "\n/// Ready Siri phrases of the modules, inlined by tools/pocket.py from their appShortcuts files.\n"
        "struct PocketAppShortcuts: AppShortcutsProvider {\n"
        "    static var appShortcuts: [AppShortcut] {\n"
        f"{fragments}"
        "    }\n"
        "}\n"
    ) if fragments else ""
    refresh_shortcuts = "PocketAppShortcuts.updateAppShortcutParameters()" if fragments else ""
    build_date = dt.datetime.now().strftime("%Y-%m-%d %H:%M")
    GENERATED_SWIFT.parent.mkdir(parents=True, exist_ok=True)
    GENERATED_SWIFT.write_text(
        "// Generated by tools/pocket.py generate from .modules/lock.json. Do not edit: run `make project`.\n"
        f"{'import AppIntents' + chr(10) if intents or fragments else ''}import PocketKit\n"
        f"{imports}\n"
        "enum GeneratedModules {\n"
        f"    static let buildDate = {swift_string(build_date)}\n"
        f"    /// \"git\" (from repositories), \"local\" (working copies) or \"mixed\".\n"
        f"    static let syncMode = {swift_string(sync_mode)}\n"
        f"    static let kitCommit = {swift_string(lock['kit']['commit'])}\n\n"
        "    /// Every embedded module, in apps.json order.\n"
        "    @MainActor static var all: [ModuleRegistration] {\n"
        "        [\n"
        f"{registrations}"
        "        ]\n"
        "    }\n\n"
        "    /// Re-reads the parameters of the Siri phrases (e.g. scene names) after a module changed them.\n"
        "    static func refreshAppShortcuts() {\n"
        f"        {refresh_shortcuts}\n"
        "    }\n"
        "}\n"
        f"{intents_package}"
        f"{shortcuts}",
        encoding="utf-8",
    )
    info(f"generated glue for {len(modules)} module(s): {', '.join(m['id'] for m in modules) or '—'}")
    render_hub_icon(modules, force=False)


def add_widget_extension(spec: dict, modules: list[dict]) -> None:
    """Adds the PocketWidgets app extension when any module declares widgets: one WidgetKit
    extension for the whole hub whose bundle lists each module's widgets. The extension and
    the app share the hub App Group, where modules keep the data their widgets read."""
    with_widgets = [m for m in modules if m.get("widgets")]
    if GENERATED_WIDGETS.exists():
        shutil.rmtree(GENERATED_WIDGETS)
    if not with_widgets:
        return
    GENERATED_WIDGETS.mkdir(parents=True)
    imports = "".join(f"import {m['widgets']['product']}\n" for m in with_widgets)
    entries = [f"{m['widgets']['product']}.{m['widgets']['entry']}" for m in with_widgets]
    # WidgetBundleBuilder takes up to 10 children; each module contributes one group.
    if len(entries) > 10:
        raise PocketError("more than 10 modules with widgets: group them in tools/pocket.py")
    (GENERATED_WIDGETS / "PocketWidgets.swift").write_text(
        "// Generated by tools/pocket.py generate from .modules/lock.json. Do not edit.\n"
        "import AppIntents\nimport SwiftUI\nimport WidgetKit\n"
        f"{imports}\n"
        "@main\n"
        "struct PocketWidgetBundle: WidgetBundle {\n"
        "    var body: some Widget {\n"
        + "".join(f"        {e}.widgets\n" for e in entries)
        + "    }\n}\n\n"
        "/// Registers the App Intents of interactive widget buttons defined in module packages.\n"
        "struct PocketWidgetIntents: AppIntentsPackage {\n"
        f"    static var includedPackages: [any AppIntentsPackage.Type] {{ [{', '.join(e + '.self' for e in entries)}] }}\n"
        "}\n",
        encoding="utf-8",
    )
    spec["targets"][WIDGETS_TARGET] = {
        "type": "app-extension",
        "platform": "iOS",
        "sources": [{"path": str(GENERATED_WIDGETS.relative_to(ROOT)), "excludes": ["Info.plist"]}],
        "configFiles": {"Debug": "Config/Widgets.xcconfig", "Release": "Config/Widgets.xcconfig"},
        "settings": {"base": {"SWIFT_VERSION": "6.0", "TARGETED_DEVICE_FAMILY": "1", "GENERATE_INFOPLIST_FILE": "NO"}},
        "entitlements": {
            "path": str((GENERATED_WIDGETS / "PocketWidgets.entitlements").relative_to(ROOT)),
            "properties": {"com.apple.security.application-groups": ["$(POCKET_APP_GROUP)"]},
        },
        "info": {
            "path": str((GENERATED_WIDGETS / "Info.plist").relative_to(ROOT)),
            "properties": {
                "CFBundleDisplayName": "Pocket",
                "CFBundleShortVersionString": "$(MARKETING_VERSION)",
                "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
                "CFBundleDevelopmentRegion": "uk",
                "CFBundleLocalizations": ["uk", "ru", "en"],
                "PocketAppGroup": "$(POCKET_APP_GROUP)",
                "PocketLinkScheme": "pockethub",
                "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"},
            },
        },
        "dependencies": [{"package": m["directory"], "product": m["widgets"]["product"]} for m in with_widgets],
    }
    spec["targets"][HUB_TARGET]["dependencies"].append({"target": WIDGETS_TARGET, "embed": True})
    info(f"widgets: {', '.join(m['id'] for m in with_widgets)}")


# ---------------------------------------------------------------- hub icon

def hub_icon_modules(modules: list[dict]) -> list[dict]:
    """Modules shown on the hub icon: `hubIcon.order` first, then apps.json (connection)
    order, at most `hubIcon.max`. With more apps than that the icon stops changing."""
    config = load_json(APPS_FILE).get("hubIcon", {})
    limit = int(config.get("max", HUB_ICON_DEFAULT_MAX))
    if not 1 <= limit <= 9:
        raise PocketError("apps.json: hubIcon.max must be between 1 and 9")
    by_id = {m["id"]: m for m in modules}
    order = [i for i in config.get("order", []) if i in by_id]
    for unknown in set(config.get("order", [])) - set(by_id):
        warn(f"apps.json: hubIcon.order mentions unknown module '{unknown}'")
    ordered = [by_id[i] for i in order] + [m for m in modules if m["id"] not in order]
    return ordered[:limit]


def icon_tile(module: dict) -> str:
    icon = module.get("icon") or DEFAULT_MODULE_ICON
    if "image" in icon:
        return f"image={MODULES_DIR / module['directory'] / icon['image']}"
    return f"symbol={icon['symbol']},{icon.get('color', DEFAULT_MODULE_ICON['color'])}"


def render_hub_icon(modules: list[dict], force: bool) -> None:
    """Writes Generated/Icon.xcassets/AppIcon.appiconset: a folder-style icon with the
    icons of the embedded modules. Skipped when nothing that affects it changed."""
    tiles = [icon_tile(m) for m in hub_icon_modules(modules)]
    digest = hashlib.sha256(ICON_SCRIPT.read_bytes())
    for tile in tiles:
        digest.update(tile.encode())
        if tile.startswith("image="):
            digest.update(Path(tile[len("image="):]).read_bytes())
    iconset = GENERATED_ICONS / "AppIcon.appiconset"
    stamp = iconset / ".inputs.sha256"
    if not force and stamp.exists() and stamp.read_text() == digest.hexdigest() and (iconset / "AppIcon.png").exists():
        return
    iconset.mkdir(parents=True, exist_ok=True)
    write_json(GENERATED_ICONS / "Contents.json", {"info": {"author": "xcode", "version": 1}})
    # A single 1024 px image: Xcode derives every size iOS needs from it.
    write_json(iconset / "Contents.json", {
        "images": [{"filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
        "info": {"author": "xcode", "version": 1},
    })
    run(["swift", str(ICON_SCRIPT), str(iconset / "AppIcon.png"), *tiles])
    stamp.write_text(digest.hexdigest())
    info(f"hub icon: {len(tiles)} app(s)")


def cmd_icon(args: argparse.Namespace) -> None:
    if not LOCK_FILE.exists():
        raise PocketError("no .modules/lock.json yet: run `make sync` (or `make weekly`) first")
    render_hub_icon(load_json(LOCK_FILE)["modules"], force=args.force)


# ---------------------------------------------------------------- device

def cmd_device(args: argparse.Namespace) -> None:
    """Prints the hardware UDID of the wanted (or the only connected) iPhone."""
    out = ROOT / "build" / "devices.json"
    out.parent.mkdir(exist_ok=True)
    run(["xcrun", "devicectl", "list", "devices", "--json-output", str(out), "--quiet"], check=False)
    try:
        devices = load_json(out).get("result", {}).get("devices", [])
    except PocketError:
        devices = []
    candidates = []
    for device in devices:
        hardware = device.get("hardwareProperties", {})
        props = device.get("deviceProperties", {})
        connection = device.get("connectionProperties", {})
        if hardware.get("platform") != "iOS" or connection.get("pairingState") != "paired":
            continue
        if connection.get("tunnelState") == "unavailable":
            continue
        candidates.append((props.get("name", ""), hardware.get("udid", ""), device.get("identifier", "")))
    wanted = args.name.strip() if args.name else ""
    if wanted:
        candidates = [c for c in candidates if wanted in (c[0], c[1], c[2])]
    if not candidates:
        raise PocketError(
            f"no connected iPhone{f' named {wanted!r}' if wanted else ''}. "
            "Connect it by cable (or the same Wi-Fi), unlock it, then retry. "
            "Set DEVICE in Config/Local.mk if several are connected."
        )
    if len(candidates) > 1:
        names = ", ".join(c[0] for c in candidates)
        raise PocketError(f"several iPhones available ({names}); set DEVICE=\"<name>\" in Config/Local.mk")
    print(candidates[0][1])


# ---------------------------------------------------------------- signing

def profile_of(app: Path) -> dict:
    profile = app / "embedded.mobileprovision"
    if not profile.exists():
        raise PocketError(f"{profile} not found: build for a device first")
    xml = run(["security", "cms", "-D", "-i", str(profile)])
    return plistlib.loads(xml.encode())


def cmd_signing(args: argparse.Namespace) -> None:
    profile = profile_of(Path(args.app))
    expires: dt.datetime = profile["ExpirationDate"].replace(tzinfo=dt.timezone.utc).astimezone()
    lock = load_json(LOCK_FILE) if LOCK_FILE.exists() else {}
    write_json(LAST_INSTALL, {
        "installedAt": now_iso(),
        "expiresAt": expires.replace(microsecond=0).isoformat(),
        "device": args.device or "",
        "team": profile.get("TeamName", ""),
        "profile": profile.get("Name", ""),
        "modules": [{k: m[k] for k in ("id", "commit", "mode")} for m in lock.get("modules", [])],
    })
    days = (expires - dt.datetime.now().astimezone()).total_seconds() / 86400
    info(f"signing valid until {expires:%Y-%m-%d %H:%M} ({days:.1f} days, team: {profile.get('TeamName', '?')})")


# Xcode keeps using a cached free-team profile until it has expired, so a reinstall
# would not extend the 7-day signature. Moving the profile aside makes the next
# -allowProvisioningUpdates build fetch a fresh one.
PROFILE_DIRS = [
    Path.home() / "Library" / "Developer" / "Xcode" / "UserData" / "Provisioning Profiles",
    Path.home() / "Library" / "MobileDevice" / "Provisioning Profiles",
]


def bundle_id_prefix() -> str:
    for name in ("Local.xcconfig", "App.xcconfig"):
        path = ROOT / "Config" / name
        if path.exists():
            match = re.search(r"^\s*BUNDLE_ID_PREFIX\s*=\s*(\S+)", path.read_text(encoding="utf-8"), re.M)
            if match:
                return match.group(1)
    raise PocketError("BUNDLE_ID_PREFIX not found in Config/Local.xcconfig or Config/App.xcconfig")


def cmd_renew_profiles(args: argparse.Namespace) -> None:
    base = f"{bundle_id_prefix()}.{HUB_TARGET.lower()}"
    now = dt.datetime.now(dt.timezone.utc)
    moved = 0
    for folder in PROFILE_DIRS:
        if not folder.is_dir():
            continue
        for path in sorted(folder.glob("*.mobileprovision")):
            try:
                profile = plistlib.loads(run(["security", "cms", "-D", "-i", str(path)]).encode())
            except (PocketError, plistlib.InvalidFileException):
                continue
            app_id = profile.get("Entitlements", {}).get("application-identifier", "")
            bundle = app_id.split(".", 1)[1] if "." in app_id else ""
            if bundle != base and not bundle.startswith(base + "."):
                continue
            days = (profile["ExpirationDate"].replace(tzinfo=dt.timezone.utc) - now).total_seconds() / 86400
            if days >= args.min_days:
                continue
            backup = folder.parent / f"{folder.name} (old Pocket)"
            backup.mkdir(exist_ok=True)
            shutil.move(str(path), backup / path.name)
            info(f"renew profile for {bundle} ({days:.1f} days left)")
            moved += 1
    if not moved:
        info(f"profiles for {base}: fresh enough (>= {args.min_days:g} days)")


def remaining_days() -> tuple[float, dt.datetime] | None:
    if not LAST_INSTALL.exists():
        return None
    data = load_json(LAST_INSTALL)
    expires = dt.datetime.fromisoformat(data["expiresAt"])
    return (expires - dt.datetime.now().astimezone()).total_seconds() / 86400, expires


def cmd_check_signing(args: argparse.Namespace) -> None:
    state = remaining_days()
    if state is None:
        print("Pocket has not been installed from this Mac yet (build/last-install.json missing).")
        return
    days, expires = state
    if days <= 0:
        message = f"Підпис Pocket сплив {expires:%d.%m %H:%M}. Під'єднай iPhone і виконай make weekly."
    elif days <= args.days:
        message = f"Підпис Pocket спливає {expires:%d.%m о %H:%M}. Під'єднай iPhone і виконай make weekly."
    else:
        print(f"Signing OK: {days:.1f} days left (until {expires:%Y-%m-%d %H:%M}).")
        return
    print(message)
    if args.notify:
        script = f'display notification {json.dumps(message, ensure_ascii=False)} with title "Pocket" sound name "Glass"'
        run(["osascript", "-e", script], check=False)


def launch_agent_path() -> Path:
    return Path.home() / "Library" / "LaunchAgents" / f"{LAUNCH_AGENT_LABEL}.plist"


def cmd_reminder(args: argparse.Namespace) -> None:
    path = launch_agent_path()
    domain = f"gui/{os.getuid()}"
    run(["launchctl", "bootout", domain, str(path)], check=False)
    if args.action == "uninstall":
        path.unlink(missing_ok=True)
        info("Mac signing reminder removed")
        return
    plist = {
        "Label": LAUNCH_AGENT_LABEL,
        "ProgramArguments": [shutil.which("python3") or "/usr/bin/python3", str(Path(__file__).resolve()),
                             "check-signing", "--notify", "--days", "1.5"],
        # Every day at 10:00 and 19:00; silent while more than 1.5 days are left.
        "StartCalendarInterval": [{"Hour": 10, "Minute": 0}, {"Hour": 19, "Minute": 0}],
        "StandardOutPath": str(ROOT / "build" / "signing-reminder.log"),
        "StandardErrorPath": str(ROOT / "build" / "signing-reminder.log"),
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    (ROOT / "build").mkdir(exist_ok=True)
    path.write_bytes(plistlib.dumps(plist))
    run(["launchctl", "bootstrap", domain, str(path)])
    info(f"Mac signing reminder installed ({path}); checks daily at 10:00 and 19:00")


# ---------------------------------------------------------------- status

def cmd_status(_: argparse.Namespace) -> None:
    if LOCK_FILE.exists():
        lock = load_json(LOCK_FILE)
        print(f"Synced {lock['syncedAt']}  (kit {lock['kit']['commit']}, contract v{lock['contract']})")
        for m in lock["modules"]:
            print(f"  {m['id']:<16} {m['commit']:<16} {m['mode']:<6} {m['date']}  {m['repo']}")
    else:
        print("Not synced yet: run `make sync`.")
    state = remaining_days()
    if state:
        days, expires = state
        print(f"Installed build expires {expires:%Y-%m-%d %H:%M} ({days:.1f} days left)")
    agent = "installed" if launch_agent_path().exists() else "not installed (make reminder)"
    print(f"Mac signing reminder: {agent}")


# ---------------------------------------------------------------- new module

def camel_case(identifier: str) -> str:
    return "".join(part.capitalize() for part in identifier.split("-"))


def cmd_new_module(args: argparse.Namespace) -> None:
    module_id = args.id
    if not ID_PATTERN.match(module_id) or module_id in RESERVED_IDS:
        raise PocketError(f"invalid id '{module_id}': lowercase letters, digits and '-', 2–31 chars")
    product = args.product or f"{camel_case(module_id)}App"
    repo_name = args.repo_name or f"pocket-{module_id}"
    target = (ROOT / (args.dir or f"../{repo_name}")).resolve()
    if target.exists():
        raise PocketError(f"{target} already exists")

    config = load_json(APPS_FILE)
    if any(app["id"] == module_id for app in config.get("apps", [])):
        raise PocketError(f"apps.json already has a module '{module_id}'")
    owner_url = config["kit"]["repo"].rsplit("/", 1)[0]
    repo_url = f"{owner_url}/{repo_name}.git"

    replacements = {
        "__MODULE_ID__": module_id,
        "__PRODUCT__": product,
        "__REPO_NAME__": repo_name,
        "__DISPLAY_NAME__": args.name or camel_case(module_id),
        "__REPO_URL__": repo_url,
    }

    def render(text: str) -> str:
        for key, value in replacements.items():
            text = text.replace(key, value)
        return text

    for source in sorted(TEMPLATE_DIR.rglob("*")):
        if source.is_dir() or source.name == ".DS_Store":
            continue
        relative = render(str(source.relative_to(TEMPLATE_DIR)))
        if relative.endswith(".template"):
            relative = relative[: -len(".template")]
        destination = target / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(render(source.read_text(encoding="utf-8")), encoding="utf-8")
    info(f"created {target}")

    run(["git", "init", "--quiet", "-b", "main"], cwd=target)
    run(["git", "add", "-A"], cwd=target)
    run(["git", "commit", "--quiet", "-m", f"Create {product} module from the Pocket template"], cwd=target)

    if args.github:
        slug = "/".join(repo_url.removesuffix(".git").rsplit("/", 2)[-2:])
        info(f"create private GitHub repository {slug}")
        run(["gh", "repo", "create", slug, "--private", "--source", str(target), "--remote", "origin", "--push"], cwd=target)

    if not args.no_register:
        local_path = os.path.relpath(target, ROOT)
        config.setdefault("apps", []).append({"id": module_id, "repo": repo_url, "ref": "main", "localPath": local_path})
        write_json(APPS_FILE, config)
        info(f"registered '{module_id}' in apps.json")

    print(f"\nNext: edit {target}/Sources/{product}, then `make local` to try it on the iPhone.")
    if not args.github:
        print(f"Publish it with: cd {target} && gh repo create {repo_name} --private --source . --push")


# ---------------------------------------------------------------- main

def main() -> None:
    parser = argparse.ArgumentParser(prog="pocket", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("sync", help="fetch the kit and all modules into .modules/")
    p.add_argument("--local", action="store_true", help="copy from localPath working copies instead of git")
    p.add_argument("--pull-hub", action="store_true", help="also git pull the hub repository itself")
    p.set_defaults(func=cmd_sync)

    sub.add_parser("generate", help="write Generated/modules.yml and App/Generated/ModuleRegistry.swift").set_defaults(func=cmd_generate)

    p = sub.add_parser("icon", help="render the hub app icon from the embedded modules' icons")
    p.add_argument("--force", action="store_true", help="render even if nothing changed")
    p.set_defaults(func=cmd_icon)

    p = sub.add_parser("device", help="print the UDID of the connected iPhone")
    p.add_argument("name", nargs="?", default="", help="device name, UDID or identifier")
    p.set_defaults(func=cmd_device)

    p = sub.add_parser("signing", help="record the signing expiry of a built app")
    p.add_argument("app", help="path to Pocket.app")
    p.add_argument("--device", default="")
    p.set_defaults(func=cmd_signing)

    p = sub.add_parser("renew-profiles", help="move aside Pocket profiles that expire soon so Xcode fetches fresh ones")
    p.add_argument("--min-days", type=float, default=6.0)
    p.set_defaults(func=cmd_renew_profiles)

    p = sub.add_parser("check-signing", help="warn when the installed build is about to expire")
    p.add_argument("--notify", action="store_true", help="show a macOS notification")
    p.add_argument("--days", type=float, default=1.5)
    p.set_defaults(func=cmd_check_signing)

    p = sub.add_parser("reminder", help="install or remove the daily Mac signing reminder")
    p.add_argument("action", choices=["install", "uninstall"])
    p.set_defaults(func=cmd_reminder)

    sub.add_parser("status", help="show synced modules and signing state").set_defaults(func=cmd_status)

    p = sub.add_parser("new-module", help="scaffold a new module repository next to the hub")
    p.add_argument("--id", required=True, help="module id, e.g. habits")
    p.add_argument("--name", help="display name (Ukrainian)")
    p.add_argument("--product", help="Swift module name (default: <Id>App)")
    p.add_argument("--repo-name", help="repository name (default: pocket-<id>)")
    p.add_argument("--dir", help="where to create it (default: ../<repo-name>)")
    p.add_argument("--github", action="store_true", help="create a private GitHub repo and push")
    p.add_argument("--no-register", action="store_true", help="do not add it to apps.json")
    p.set_defaults(func=cmd_new_module)

    args = parser.parse_args()
    try:
        args.func(args)
    except PocketError as error:
        warn(str(error))
        sys.exit(1)


if __name__ == "__main__":
    main()
