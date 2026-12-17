#!/usr/bin/env python3
"""Measure the macOS read-only scanner on a fixed, isolated fixture."""

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import platform
import stat
from statistics import median
import subprocess
import tempfile
from time import perf_counter


SECTIONS = 24
GROUPS_PER_SECTION = 5
FILES_PER_GROUP = 100
FILE_SIZES = (512, 4096, 12288)
CANCEL_AFTER = 3
MEBIBYTE = 1024 * 1024


def create_fixture(base):
    project = base / "project"
    outsider = base / "outside-scan.bin"
    outsider.write_bytes(b"OUTSIDE" * 2048)
    contents = [bytes([0x41 + index]) * size for index, size in enumerate(FILE_SIZES)]
    for section in range(SECTIONS):
        for group in range(GROUPS_PER_SECTION):
            folder = project / f"section-{section:02d}" / f"group-{group:02d}"
            folder.mkdir(parents=True)
            for index in range(FILES_PER_GROUP):
                (folder / f"file-{index:03d}").write_bytes(contents[index % len(contents)])

    for section in range(SECTIONS):
        folder = project / f"section-{section:02d}"
        other = project / f"section-{(section - 1) % SECTIONS:02d}"
        os.link(folder / "group-00/file-000", folder / "group-01/local-hard-link")
        os.link(other / "group-00/file-001", folder / "group-02/shared-hard-link")
        (folder / "outside-symbolic-link").symlink_to(outsider)
    return project


def manifest(base):
    result = {}

    def capture(path):
        info = path.lstat()
        if stat.S_ISREG(info.st_mode):
            fingerprint = sha256(path.read_bytes()).hexdigest()
        elif stat.S_ISLNK(info.st_mode):
            fingerprint = os.readlink(path)
        else:
            fingerprint = None
        result[path.relative_to(base)] = (
            info.st_mode, info.st_dev, info.st_ino, info.st_size, info.st_blocks,
            info.st_mtime_ns, info.st_ctime_ns, fingerprint,
        )

    for directory, subdirectories, files in os.walk(base, followlinks=False):
        root = Path(directory)
        capture(root)
        for name in subdirectories + files:
            capture(root / name)
    return result


def expected_usage(snapshot, section_count):
    identities = set()
    logical, allocated, links = 0, 0, 0
    sections = {f"section-{index:02d}" for index in range(section_count)}
    for path, entry in snapshot.items():
        if len(path.parts) < 2 or path.parts[0] != "project" or path.parts[1] not in sections:
            continue
        mode, device, inode, size, blocks = entry[:5]
        if stat.S_ISLNK(mode):
            links += 1
        elif stat.S_ISREG(mode) and (device, inode) not in identities:
            identities.add((device, inode))
            logical += size
            allocated += blocks * 512
    return len(identities), logical, allocated, links


def build_probe(repository, directory):
    binary = directory / "scan-probe"
    cache = directory / "swift-cache"
    sources = sorted((repository / "Sources" / "StorageCore").glob("*.swift"))
    subprocess.run([
        "xcrun", "swiftc", "-O", "-parse-as-library", "-module-cache-path", str(cache),
        *map(str, sources), str(repository / "scripts" / "BenchmarkStorageProbe.swift"), "-o", str(binary),
    ], check=True)
    return binary


def measure(binary, arguments):
    with tempfile.TemporaryFile() as output:
        start = perf_counter()
        with subprocess.Popen([str(binary), *arguments], stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
            process.returncode = os.waitstatus_to_exitcode(status)
        wall_milliseconds = (perf_counter() - start) * 1000
        if process.returncode != 0:
            raise RuntimeError(f"Scan probe exited with status {process.returncode}")
        output.seek(0)
        measurement = json.load(output)
    measurement["processWallMilliseconds"] = wall_milliseconds
    measurement["userCPUMilliseconds"] = usage.ru_utime * 1000
    measurement["systemCPUMilliseconds"] = usage.ru_stime * 1000
    measurement["peakRSSMiB"] = usage.ru_maxrss / MEBIBYTE
    return measurement


def verify(measurement, expected, completed, cancelled=False):
    _, logical, allocated, links = expected
    target = (logical, allocated, links, completed, cancelled, cancelled)
    observed = tuple(measurement[key] for key in (
        "logicalBytes", "allocatedBytes", "skippedLinks", "completed", "cancelled", "incomplete",
    ))
    if observed != target:
        raise RuntimeError(f"Fixture result differed from the independent manifest: {observed} != {target}")


def show(label, measurement):
    print(f"{label:18} {measurement['scanMilliseconds']:8.2f} ms scan | "
          f"{measurement['processWallMilliseconds']:8.2f} ms process | "
          f"{measurement['userCPUMilliseconds']:7.2f} + {measurement['systemCPUMilliseconds']:7.2f} ms CPU | "
          f"{measurement['peakRSSMiB']:6.2f} MiB peak RSS")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--warm-runs", type=int, default=5, help="number of warmed repeats (default: 5)")
    parser.add_argument("--installed", action="store_true", help="also time supported installed locations, omitting app names and sizes")
    arguments = parser.parse_args()
    if platform.system() != "Darwin" or arguments.warm_runs < 1:
        parser.error("requires macOS and at least one warmed repeat")

    repository = Path(__file__).resolve().parent.parent
    with tempfile.TemporaryDirectory(prefix="storage-map-benchmark-") as temporary:
        directory = Path(temporary).resolve()
        binary = build_probe(repository, directory)
        fixture = directory / "fixture"
        fixture.mkdir()
        project = create_fixture(fixture)
        baseline = manifest(fixture)
        expected = expected_usage(baseline, SECTIONS)
        if expected[0] != SECTIONS * GROUPS_PER_SECTION * FILES_PER_GROUP:
            raise RuntimeError("Unexpected count of independent synthetic file identities")

        first = measure(binary, [str(project), str(SECTIONS), "0"])
        verify(first, expected, SECTIONS)
        warm = []
        for _ in range(arguments.warm_runs):
            measurement = measure(binary, [str(project), str(SECTIONS), "0"])
            verify(measurement, expected, SECTIONS)
            warm.append(measurement)

        stopped = measure(binary, [str(project), str(SECTIONS), str(CANCEL_AFTER)])
        verify(stopped, expected_usage(baseline, CANCEL_AFTER), CANCEL_AFTER, cancelled=True)
        if manifest(fixture) != baseline:
            raise RuntimeError("The fixture changed during the benchmark")

        print(f"{platform.machine()} macOS {platform.mac_ver()[0]}")
        print(f"Fixture: {expected[0]:,} unique files, {SECTIONS * 2} hard-link aliases, {expected[3]} symbolic links")
        show("First traversal", first)
        show(f"Warm median ({len(warm)})", {key: median(row[key] for row in warm) for key in (
            "scanMilliseconds", "processWallMilliseconds", "userCPUMilliseconds",
            "systemCPUMilliseconds", "peakRSSMiB",
        )})
        print(f"Warm scan range: {min(row['scanMilliseconds'] for row in warm):.2f}–"
              f"{max(row['scanMilliseconds'] for row in warm):.2f} ms")
        show("Cancelled scan", stopped)
        print(f"Cancellation after {CANCEL_AFTER} sections returned in {stopped['cancellationMilliseconds']:.3f} ms")
        print("Verified allocated and logical bytes, coverage, link counts, and the unchanged fixture manifest.")

        if arguments.installed:
            installed = measure(binary, ["--installed"])
            show("Installed scan", installed)
            print(f"Installed locations: {installed['completed']} / {installed['targets']} app scopes complete")


if __name__ == "__main__":
    main()
