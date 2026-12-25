#!/usr/bin/env python3
"""Unpack Android erofs/ext4 partition images without root or loop mounts.

Outputs the extracted directory tree and UN1CA-compatible fs_config-<part> and
file_context-<part> files matching scripts/extract_fw.sh conventions.
"""

from __future__ import annotations

import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

REGEX_META_RE = re.compile(r"(?<!\\)([.+\[\]*])")


def escape_fc_path(path: str) -> str:
    return REGEX_META_RE.sub(r"\\\1", path)


def normalize_mode(mode_str: str) -> str:
    mode_str = mode_str.strip().lstrip("0")
    return mode_str if mode_str else "0"


def normalize_cap(cap_str: str | None) -> str:
    if not cap_str:
        return "capabilities=0x0"
    if cap_str.startswith("capabilities="):
        val = cap_str.split("=", 1)[1].lower()
        return f"capabilities={val if val else '0x0'}"
    return f"capabilities={cap_str.lower()}"


def chmod_tree_writable(root: Path) -> None:
    """Ensure extracted non-symlink dirs/files are readable/writable by owner."""
    if not root.exists():
        return
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        dp = Path(dirpath)
        try:
            st = dp.lstat()
            if not stat.S_ISLNK(st.st_mode):
                os.chmod(dp, stat.S_IMODE(st.st_mode) | 0o700)
        except OSError:
            pass
        for name in filenames:
            fp = dp / name
            try:
                st = fp.lstat()
                if not stat.S_ISLNK(st.st_mode):
                    os.chmod(fp, stat.S_IMODE(st.st_mode) | 0o600)
            except OSError:
                pass
        for name in dirnames:
            sub = dp / name
            try:
                st = sub.lstat()
                if not stat.S_ISLNK(st.st_mode):
                    os.chmod(sub, stat.S_IMODE(st.st_mode) | 0o700)
            except OSError:
                pass


def apply_system_caps(fs_entries: list[str], partition: str) -> list[str]:
    if partition != "system":
        return fs_entries
    out: list[str] = []
    for line in fs_entries:
        path_part = line.split(" ", 1)[0]
        if "run-as" in path_part or "simpleperf_app_runner" in path_part:
            line = re.sub(r"capabilities=0x[0-9a-fA-F]+", "capabilities=0xc0", line)
        out.append(line)
    return out


def unpack_erofs(img: Path, out_dir: Path, fs_cfg_out: Path, fc_out: Path, partition: str) -> None:
    img_base = img.stem
    if img.name.endswith(".img"):
        img_base = img.name[:-4]

    nproc = str(os.cpu_count() or 4)
    with tempfile.TemporaryDirectory(prefix="erofs_unpack_", dir=out_dir.parent) as tmp:
        tmp_path = Path(tmp)
        cmd = [
            "extract.erofs",
            "-i", str(img),
            "-x", "-f", "-s",
            f"-T{nproc}",
            "-o", str(tmp_path),
        ]
        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if res.returncode != 0:
            sys.stderr.write(res.stdout)
            raise RuntimeError(f"extract.erofs failed for {img} (rc={res.returncode})")

        extracted_tree = tmp_path / img_base
        if not extracted_tree.is_dir():
            # Fallback if extract.erofs appended _img
            alt = tmp_path / f"{img.name}_img"
            if alt.is_dir():
                extracted_tree = alt
            else:
                raise RuntimeError(f"extract.erofs did not create tree in {tmp_path}: {list(tmp_path.iterdir())}")

        if out_dir.exists():
            chmod_tree_writable(out_dir)
            shutil.rmtree(out_dir)
        shutil.move(str(extracted_tree), str(out_dir))
        chmod_tree_writable(out_dir)

        lost_found = out_dir / "lost+found"
        if lost_found.exists() or lost_found.is_symlink():
            if lost_found.is_dir() and not lost_found.is_symlink():
                shutil.rmtree(lost_found)
            else:
                lost_found.unlink()

        is_sar = partition == "system" and (out_dir / "system").is_dir()
        cfg_dir = tmp_path / "config"
        raw_fs = cfg_dir / f"{img_base}_fs_config"
        raw_fc = cfg_dir / f"{img_base}_file_contexts"
        if not raw_fs.is_file() or not raw_fc.is_file():
            raise RuntimeError(f"Missing extract.erofs configs in {cfg_dir}: {list(cfg_dir.iterdir())}")

        prefix = f"{img_base}/"
        fc_prefix = f"/{img_base}"

        fs_lines: list[str] = []
        seen_fs_paths: set[str] = set()
        for raw_line in raw_fs.read_text(encoding="utf-8", errors="surrogateescape").splitlines():
            if not raw_line.strip():
                continue
            parts = raw_line.split()
            if len(parts) < 4:
                continue
            p, uid, gid, mode = parts[0], parts[1], parts[2], normalize_mode(parts[3])
            cap = normalize_cap(parts[4] if len(parts) >= 5 else None)
            if p == "/" or p == prefix or p == img_base:
                rel = ""
            elif p.startswith(prefix):
                rel = p[len(prefix):]
            else:
                rel = p.lstrip("/")

            if rel == "lost+found" or rel.startswith("lost+found/"):
                continue

            if rel == "":
                out_path = ""
            elif is_sar:
                out_path = rel
            else:
                out_path = f"{partition}/{rel}"

            if out_path in seen_fs_paths:
                continue
            seen_fs_paths.add(out_path)
            fs_lines.append(f"{out_path} {uid} {gid} {mode} {cap}")

        fs_lines = apply_system_caps(fs_lines, partition)
        fs_lines.sort()

        fc_lines: list[str] = []
        seen_fc_paths: set[str] = set()
        for raw_line in raw_fc.read_text(encoding="utf-8", errors="surrogateescape").splitlines():
            if not raw_line.strip():
                continue
            parts = raw_line.rsplit(" ", 1)
            if len(parts) != 2:
                continue
            p, label = parts[0], parts[1].strip()
            if p in ("/", fc_prefix, f"{fc_prefix}/"):
                rel = ""
            elif p.startswith(f"{fc_prefix}/"):
                rel = p[len(fc_prefix) + 1:]
            else:
                rel = p.lstrip("/")

            if rel in ("lost+found", r"lost\+found") or rel.startswith(("lost+found/", r"lost\+found/")):
                continue

            if rel == "":
                out_path = "/" if is_sar else f"/{partition}"
            elif is_sar:
                out_path = f"/{escape_fc_path(rel)}"
            else:
                out_path = f"/{partition}/{escape_fc_path(rel)}"

            if out_path in seen_fc_paths:
                continue
            seen_fc_paths.add(out_path)
            fc_lines.append(f"{out_path} {label}")

        fc_lines.sort()
        fs_cfg_out.write_text("\n".join(fs_lines) + "\n", encoding="utf-8", errors="surrogateescape")
        fc_out.write_text("\n".join(fc_lines) + "\n", encoding="utf-8", errors="surrogateescape")


def _debugfs_quote(path: str) -> str:
    return '"' + path.replace("\\", "\\\\").replace('"', '\\"') + '"'


def unpack_ext4(img: Path, out_dir: Path, fs_cfg_out: Path, fc_out: Path, partition: str) -> None:
    if out_dir.exists():
        chmod_tree_writable(out_dir)
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    res = subprocess.run(
        ["debugfs", "-R", f'rdump / "{out_dir}"', str(img)],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if not any(out_dir.iterdir()):
        raise RuntimeError(f"debugfs rdump extracted nothing from {img}: {res.stderr}")

    # Collect all relative paths before deleting lost+found (matching extract_fw.sh)
    rel_paths: list[str] = [""]
    for dirpath, dirnames, filenames in os.walk(out_dir, followlinks=False):
        dirnames.sort()
        filenames.sort()
        dp = Path(dirpath)
        for name in dirnames + filenames:
            full = dp / name
            rel = full.relative_to(out_dir).as_posix()
            if rel == "lost+found" or rel.startswith("lost+found/"):
                continue
            rel_paths.append(rel)

    chmod_tree_writable(out_dir)
    lost_found = out_dir / "lost+found"
    if lost_found.exists() or lost_found.is_symlink():
        if lost_found.is_dir() and not lost_found.is_symlink():
            shutil.rmtree(lost_found)
        else:
            lost_found.unlink()

    rel_paths = sorted(set(rel_paths))
    is_sar = partition == "system" and (out_dir / "system").is_dir()

    with tempfile.NamedTemporaryFile("w", encoding="utf-8", delete=False) as cmd_f:
        cmd_path = Path(cmd_f.name)
        for rel in rel_paths:
            dpath = "/" if rel == "" else f"/{rel}"
            cmd_f.write(f"stat {_debugfs_quote(dpath)}\n")

    try:
        stat_proc = subprocess.run(
            ["debugfs", "-f", str(cmd_path), str(img)],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            errors="surrogateescape",
        )
        if stat_proc.returncode != 0:
            raise RuntimeError(f"debugfs stat batch failed for {img} (rc={stat_proc.returncode})")
    finally:
        cmd_path.unlink(missing_ok=True)

    meta: dict[str, tuple[str, str, str, str]] = {}
    cur_idx = -1
    uid = gid = mode = label = ""
    mode_re = re.compile(r"\bMode:\s+([0-7]+)")
    user_re = re.compile(r"^User:\s+(\d+)\s+Group:\s+(\d+)")
    sel_re = re.compile(r'^\s+security\.selinux\s+.*=\s+"(.*)"\s*$')

    def flush() -> None:
        if 0 <= cur_idx < len(rel_paths):
            meta[rel_paths[cur_idx]] = (uid, gid, mode, label)

    for line in stat_proc.stdout.splitlines():
        if line.startswith("debugfs: stat "):
            flush()
            cur_idx += 1
            uid = gid = mode = label = ""
            continue
        m = mode_re.search(line)
        if m and not mode:
            mode = normalize_mode(m.group(1))
        m = user_re.match(line)
        if m:
            uid, gid = m.group(1), m.group(2)
        m = sel_re.match(line)
        if m:
            val = m.group(1)
            if val.endswith("\\000"):
                val = val[:-4]
            label = val
    flush()

    if len(meta) != len(rel_paths):
        raise RuntimeError(f"debugfs metadata count mismatch for {img}: got {len(meta)}, expected {len(rel_paths)}")

    # Check if any entry lacked security.selinux in stat output and fetch via ea_get
    missing_label = [rel for rel, vals in meta.items() if not vals[3]]
    if missing_label:
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", delete=False) as ea_f:
            ea_path = Path(ea_f.name)
            for rel in missing_label:
                dpath = "/" if rel == "" else f"/{rel}"
                ea_f.write(f"ea_get -V {_debugfs_quote(dpath)} security.selinux\n")
        try:
            ea_proc = subprocess.run(
                ["debugfs", "-f", str(ea_path), str(img)],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
                errors="surrogateescape",
            )
            idx = -1
            for line in ea_proc.stdout.splitlines():
                if line.startswith("debugfs: ea_get "):
                    idx += 1
                    continue
                if 0 <= idx < len(missing_label):
                    val = line.strip().rstrip("\x00")
                    if val.startswith("u:"):
                        rel = missing_label[idx]
                        u, g, mo, _ = meta[rel]
                        meta[rel] = (u, g, mo, val)
        finally:
            ea_path.unlink(missing_ok=True)

    # Default missing label on empty/unlabeled files only if still empty -> error out loudly
    still_missing = [rel for rel, vals in meta.items() if not vals[0] or not vals[1] or not vals[2] or not vals[3]]
    if still_missing:
        raise RuntimeError(
            f"Incomplete ext4 metadata for {img} (first 10): "
            + ", ".join(f"{r!r}={meta[r]}" for r in still_missing[:10])
        )

    fs_lines: list[str] = []
    fc_lines: list[str] = []
    for rel in rel_paths:
        u, g, mo, lbl = meta[rel]
        if rel == "":
            fs_path = ""
            fc_path = "/" if is_sar else f"/{partition}"
        elif is_sar:
            fs_path = rel
            fc_path = f"/{escape_fc_path(rel)}"
        else:
            fs_path = f"{partition}/{rel}"
            fc_path = f"/{partition}/{escape_fc_path(rel)}"
        fs_lines.append(f"{fs_path} {u} {g} {mo} capabilities=0x0")
        fc_lines.append(f"{fc_path} {lbl}")

    fs_lines = apply_system_caps(fs_lines, partition)
    fs_lines.sort()
    fc_lines.sort()
    fs_cfg_out.write_text("\n".join(fs_lines) + "\n", encoding="utf-8", errors="surrogateescape")
    fc_out.write_text("\n".join(fc_lines) + "\n", encoding="utf-8", errors="surrogateescape")


def main() -> int:
    if len(sys.argv) != 7:
        sys.stderr.write(
            "Usage: userspace_unpack.py <erofs|ext4> <image> <out_dir> <fs_config> <file_context> <partition>\n"
        )
        return 1
    fs_type, img_s, out_s, fs_cfg_s, fc_s, partition = sys.argv[1:]
    img = Path(img_s).resolve()
    out_dir = Path(out_s).resolve()
    fs_cfg_out = Path(fs_cfg_s).resolve()
    fc_out = Path(fc_s).resolve()

    if fs_type == "erofs":
        unpack_erofs(img, out_dir, fs_cfg_out, fc_out, partition)
    elif fs_type == "ext4":
        unpack_ext4(img, out_dir, fs_cfg_out, fc_out, partition)
    else:
        raise RuntimeError(f"Unsupported filesystem type: {fs_type}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
