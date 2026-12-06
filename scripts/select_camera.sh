#!/bin/bash
# shellcheck disable=SC2001,SC2162
#
# Camera selection script for Thingino firmware
# Supports fzf, whiptail, dialog, and numbered list fallback
#
# Usage: select_camera.sh <cameras_dir> <memo_file> [prompt_for_ip] [suggested_camera]
#
# suggested_camera: optional camera name to offer first (e.g., auto-detected from device)
# Returns: Camera directory name (not full path)
#

set -euo pipefail

cameras_dir="$1"
memo_file="$2"
ip_memo_file="${memo_file}.ip"
prompt_for_ip="${3:-1}"
suggested_camera="${4:-}"

if [ -z "$cameras_dir" ] || [ -z "$memo_file" ]; then
	echo "ERROR: Usage: $0 <cameras_dir> <memo_file> [prompt_for_ip]" >&2
	exit 1
fi

if [ ! -d "$cameras_dir" ]; then
	echo "ERROR: Camera configs directory not found: $cameras_dir" >&2
	exit 1
fi

# Get list of cameras (list subdirectories in cameras_dir, sorted)
cameras=()
while IFS= read -r name; do
	cameras+=("$name")
done < <(find "$cameras_dir" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)

if [ ${#cameras[@]} -eq 0 ]; then
	echo "ERROR: No camera configs found in $cameras_dir" >&2
	exit 1
fi

selected_camera=""

green=$'\e[32m'
red=$'\e[31m'
reset=$'\e[0m'

# If a suggested camera was provided (e.g., from SSH auto-detection), offer it first.
if [ -n "$suggested_camera" ] && [ -d "$cameras_dir/$suggested_camera" ]; then
	echo "" >&2
	printf '%s\n' "${green}Detected from device: $suggested_camera${reset}" >&2
	read -r -n 1 -s -p "${green}Use this camera? [Y/n]: ${reset}" use_suggested >&2
	echo "" >&2
	if [ -z "$use_suggested" ] || [ "$use_suggested" = "y" ] || [ "$use_suggested" = "Y" ]; then
		selected_camera="$suggested_camera"
	fi
fi

prompt_ip_address() {
	local current_ip new_ip

	current_ip=""
	if [ -f "$ip_memo_file" ]; then
		current_ip=$(cat "$ip_memo_file")
	fi

	if [ -n "$current_ip" ]; then
		echo "Current IP for $selected_camera: $current_ip" >&2
		read -r -p "IP address [$current_ip] [Enter=keep, -=clear]: " new_ip >&2
		if [ -z "$new_ip" ]; then
			return 0
		fi
	else
		read -r -p "IP address [Enter=skip]: " new_ip >&2
		if [ -z "$new_ip" ]; then
			rm -f "$ip_memo_file"
			return 0
		fi
	fi

	if [ "$new_ip" = "-" ]; then
		rm -f "$ip_memo_file"
		return 0
	fi

	printf '%s\n' "$new_ip" > "$ip_memo_file"
}

# Check if there's a previous selection (only if no suggestion was accepted)
if [ -z "$selected_camera" ] && [ -f "$memo_file" ]; then
	prev_camera=$(cat "$memo_file")
	if [ -n "$prev_camera" ] && [ -d "$cameras_dir/$prev_camera" ]; then
		echo "" >&2
		printf '%s\n' "${red}Previously selected: $prev_camera${reset}" >&2
		read -r -n 1 -s -p "${red}Use this camera? [Y/n]: ${reset}" use_prev >&2
		echo "" >&2
		if [ -z "$use_prev" ] || [ "$use_prev" = "y" ] || [ "$use_prev" = "Y" ]; then
			selected_camera="$prev_camera"
		else
			rm -f "$ip_memo_file"
		fi
	else
		rm -f "$ip_memo_file"
	fi
fi

# Try fzf first (best UX) - can be disabled with USE_FZF=0
if [ -n "$selected_camera" ]; then
	:
elif [ "${USE_FZF:-1}" = "1" ] && command -v fzf >/dev/null 2>&1; then
	echo "Select camera (type to filter in order, e.g., 't20' shows t20* cameras):" >&2
	selected_camera=$(printf '%s\n' "${cameras[@]}" | fzf \
		--height=~100% \
		--layout=reverse \
		--exact \
		--prompt="Camera: " \
		--header="Select camera configuration (${#cameras[@]} available) - type to filter" \
		--preview-window=hidden | sed 's/\x1b[^a-zA-Z]*[a-zA-Z]//g')
	# Reset and clear terminal after fzf
	tput sgr0 2>/dev/null || true
	clear
	echo "" >&2

# Try whiptail (legacy compatibility)
elif command -v whiptail >/dev/null 2>&1; then
	menu_items=()
	for camera in "${cameras[@]}"; do
		menu_items+=("$camera" "")
	done
	selected_camera=$(whiptail --title "Camera Selection" \
		--menu "Select a camera config (${#cameras[@]} available):" \
		20 76 12 \
		"${menu_items[@]}" \
		3>&1 1>&2 2>&3)

# Try dialog as fallback
elif command -v dialog >/dev/null 2>&1; then
	menu_items=()
	for camera in "${cameras[@]}"; do
		menu_items+=("$camera" "")
	done
	selected_camera=$(dialog --stdout --title "Camera Selection" \
		--menu "Select a camera config (${#cameras[@]} available):" \
		20 76 12 \
		"${menu_items[@]}")

# Fallback to numbered list
else
	echo "" >&2
	echo "Available cameras (${#cameras[@]} total):" >&2
	echo "==========================================" >&2
	i=1
	for camera in "${cameras[@]}"; do
		printf "%3d) %s\n" $i "$camera" >&2
		((i++))
	done
	echo "" >&2
	read -p "Select camera number (1-${#cameras[@]}), or press Enter to cancel: " selection >&2
	if [ -z "$selection" ]; then
		echo "Cancelled" >&2
		exit 1
	fi
	if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#cameras[@]} ]; then
		echo "Invalid selection: $selection" >&2
		exit 1
	fi
	selected_camera="${cameras[$((selection-1))]}"
fi

if [ -z "$selected_camera" ]; then
	exit 1
fi

# Strip any ANSI color codes that might have been captured
selected_camera=$(echo "$selected_camera" | sed 's/\x1b[^a-zA-Z]*[a-zA-Z]//g')

# Save selection for next time
echo "$selected_camera" > "$memo_file"

if [ "$prompt_for_ip" = "1" ]; then
	prompt_ip_address
fi

# Output just the camera name
echo "$selected_camera"
