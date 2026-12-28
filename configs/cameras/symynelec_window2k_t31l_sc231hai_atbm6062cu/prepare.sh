#!/bin/sh
# Extract only the four board-specific assets from an 8 MiB factory SPI dump.
set -eu
if [ "$#" -ne 1 ] || [ "$(wc -c < "$1")" -ne 8388608 ]; then
    echo "Usage: $0 /path/to/original-8MiB-flash.bin" >&2
    exit 1
fi
profile=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
staging=$(mktemp -d "$profile/.prepare.XXXXXX")
trap 'rm -rf "$staging"' EXIT
dump=$1

extract() {
    file=${1##*/}
    unsquashfs -quiet -offset 3080192 -cat "$dump" "$1" > "$staging/$file"
    printf '%s  %s\n' "$2" "$staging/$file" | sha256sum -c -
}

extract drivers/ATBM6062C_wifi_usb.ko e67b7d35d094e07b62e7ea45b9a91767bffe7f13763d8f8257806e4ddea28c6f
extract jz/modules/sensor_sc231hai_t31.ko 2ef10b98ae50e5c52fc96f3c669034a63feeef3884990e6cc5b6e5cc5a5be208
extract jz/sensor/sc231hai-t31.bin b38bdf097be8d752bdc31a25285a9eba949d859e945b793ebee4fc285432d81e
extract jz/sensor/sc231hai-cust-t31.bin 165aa231b1934ed275ed6759f9ce172cd77c069d135c8631a356ac28aea29346

mkdir -p "$profile/vendor"
install -m 0644 "$staging"/* "$profile/vendor/"
