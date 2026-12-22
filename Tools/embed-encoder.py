"""Xcode build phase. Stage a local FFmpeg and its dylibs without modifying Homebrew."""

import os
from pathlib import Path
import re
import shutil
import subprocess


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def embed(source, folder, identity):
    # Copy the dependency graph before signing. All non-system libraries live
    # next to the executable, so no Homebrew install is needed at runtime.
    installed = {}

    def stage(original, name):
        original = original.resolve(strict=True)
        if name in installed:
            if original != installed[name]:
                raise RuntimeError(f"Different FFmpeg libraries have the same name: {name}")
            return
        installed[name] = original
        dest = folder / name
        shutil.copyfile(original, dest)
        dest.chmod(0o755)
        deps = re.findall(r"^\s+(.+?) \(compatibility version ", output("/usr/bin/otool", "-L", original), re.M)
        changes = []
        if name != "ffmpeg":
            changes += ["-id", "@loader_path/" + name]
            deps = deps[1:]  # Skip LC_ID_DYLIB.
        for dep in dict.fromkeys(deps):
            if dep.startswith(("/usr/lib/", "/System/Library/")):
                continue
            path = Path(dep.replace("@loader_path/", str(original.parent) + "/")
                        .replace("@executable_path/", str(source.resolve().parent) + "/"))
            if dep.startswith("@rpath/"):
                candidates = [original.parent, source.resolve().parent.parent / "lib", source.parent.parent / "lib"]
                path = next((base / dep[7:] for base in candidates if (base / dep[7:]).is_file()), path)
            if not path.is_absolute():
                raise RuntimeError(f"Cannot resolve {dep} in {original}")
            stage(path, path.name)
            changes += ["-change", dep, "@loader_path/" + path.name]
        if changes:
            subprocess.run(["/usr/bin/install_name_tool", *changes, dest], check=True)

    stage(source, "ffmpeg")
    for name in sorted(installed, key=lambda n: n == "ffmpeg"):
        sign = ["/usr/bin/codesign", "--force", "--sign", identity, "--timestamp=none"]
        if identity != "-":
            sign += ["--options", "runtime"]
        if name == "ffmpeg":
            sign += ["--entitlements", Path(__file__).with_name("Encoder.entitlements")]
        subprocess.run([*sign, folder / name], check=True)


def main():
    directory = Path(os.environ["SCRIPT_OUTPUT_FILE_0"])
    expected = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["CONTENTS_FOLDER_PATH"] / "Helpers"
    if directory != expected or directory.is_symlink() or expected.parent.name != "Contents":
        raise RuntimeError("Unexpected app helper directory")
    directory.mkdir(parents=True, exist_ok=True)
    for old in [directory / "ffmpeg", *directory.glob("*.dylib")]:
        old.unlink(missing_ok=True)

    custom = os.environ.get("MIFLICKS_FFMPEG")
    paths = [custom] if custom else ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
    source = next((Path(p) for p in paths if os.access(p, os.X_OK)), None)
    if source is None:
        print("warning: Encoding unavailable. Run brew install ffmpeg and rebuild miFlicks.")
        return
    if "fd" not in output(source, "-hide_banner", "-protocols").split():
        raise RuntimeError("Use FFmpeg 7 or later with the fd protocol.")
    encoders = output(source, "-hide_banner", "-encoders")
    for codec in ("libx264", "libx265", "aac", "mov_text"):
        if codec not in encoders.split():
            raise RuntimeError("FFmpeg is missing the " + codec + " encoder.")
    embed(source, directory, os.environ.get("EXPANDED_CODE_SIGN_IDENTITY") or "-")


if __name__ == "__main__":
    main()
