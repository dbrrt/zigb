set shell := ["sh", "-cu"]

# List available recipes
default:
    @just --list

# Open the native Game Boy window (macOS AppKit / Linux GTK 4)
dev *args:
    zig build -Doptimize=ReleaseFast run -- window {{args}}

# Build debug binary into zig-out/bin/zigb
build:
    zig build

# Build optimized release binary into zig-out/bin/zigb
release:
    zig build -Doptimize=ReleaseFast

# Run all library and CLI tests
test:
    zig build test --summary all

# Format all Zig source files
fmt:
    zig fmt build.zig build.zig.zon src

# Check Zig source formatting without modifying files
fmt-check:
    zig fmt --check build.zig build.zig.zon src

# Remove build caches and output artifacts
clean:
    rm -rf .zig-cache zig-out
