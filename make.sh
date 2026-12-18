#!/bin/bash
cd "$(dirname "$(readlink -f "$0")")" || exit 1
rm -rf bin
mkdir -p bin
javac -encoding UTF-8 -d bin $(find src -name "*.java") || exit 1