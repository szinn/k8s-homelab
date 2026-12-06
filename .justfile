#!/usr/bin/env -S just --justfile

set lazy
set unstable
set quiet
set script-interpreter := ['bash', '-euo', 'pipefail']
set shell := ['bash', '-euo', 'pipefail', '-c']

[private]
default:
    just -l

[doc('Run command for main cluster')]
main *args:
    export KUBECONFIG="{{ justfile_dir() }}/kubernetes/main/kubeconfig"; \
    export TALOSCONFIG="{{ justfile_dir() }}/kubernetes/main/talosconfig"; \
    just -f kubernetes/main/.justfile {{ args }}
