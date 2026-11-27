#!/usr/bin/env bash
# Sourced by review-receipt.sh and rerecord-copies.sh: the value of the first "<key>": "<value>" field of a receipt
# file. record writes values with json_escape, which this does not undo, so a value with a backslash reads back
# changed and one with a quote reads back cut short.
field() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" < "$2" | sed -n 1p; }
