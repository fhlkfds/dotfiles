#!/bin/env bash

THUMB=/tmp/hyde-mpris
THUMB_BLURRED=/tmp/hyde-mpris-blurred

if [ $# -eq 0 ]; then
    echo "Usage: $0 --title | --arturl | --artist | --position | --length | --album | --source"
    exit 1
fi

# Function to get metadata using playerctl; the value is left in REPLY.
# `exec` swaps the command-substitution subshell for playerctl, so a query
# costs one process instead of two (a redirect alone defeats bash's shortcut).
get_metadata() {
    key=$1
    REPLY=$(exec playerctl metadata --format "{{ $key }}" 2>/dev/null)
}

# Function to check if the player is Spotify
is_spotify() {
    player=$(exec playerctl -l 2>/dev/null)
    if [[ $player != *spotify* ]]; then
        echo "Not playing on Spotify"
        exit 1
    fi
}

# Function to determine the source and return an icon and text
get_source_info() {
    get_metadata "mpris:trackid"
    trackid=$REPLY
    if [[ "$trackid" == *"spotify"* ]]; then
        echo -e "Spotify "
    else
        echo ""
    fi
}

# Function to get position using playerctl
get_position() {
    playerctl position 2>/dev/null
}

# Function to convert microseconds to minutes and seconds
convert_length() {
    local length=$1
    local seconds=$((length / 1000000))
    local minutes=$((seconds / 60))
    local remaining_seconds=$((seconds % 60))
    printf "%d:%02d min" $minutes $remaining_seconds
}

# Function to convert seconds to minutes and seconds
convert_position() {
    local position=$1
    local seconds=${position%.*} # Remove fractional part if exists
    local minutes=$((seconds / 60))
    local remaining_seconds=$((seconds % 60))
    printf "%d:%02d" $minutes $remaining_seconds
}

# Function to fetch album art and create blurred version
fetch_thumb() {
    artUrl=$(playerctl -p spotify metadata --format '{{mpris:artUrl}}') 
    [[ "${artUrl}" = "$(cat "${THUMB}.inf")" ]] && return 0

    printf "%s\n" "$artUrl" > "${THUMB}.inf"

    curl -so "${THUMB}.png" "$artUrl"
    magick "${THUMB}.png" -quality 50 "${THUMB}.png"
    # Create blurred version
    magick "${THUMB}.png" -blur 200x7 -resize 1920x^ -gravity center -extent 1920x1080\! "${THUMB_BLURRED}.png"

    pkill -USR2 hyprlock
}

# Ensure player is Spotify
is_spotify

# Run fetch_thumb function in the background
{ fetch_thumb ;} || { rm -f "${THUMB}*" && exit 1;} &

# Parse the argument
case "$1" in
--title)
    get_metadata "xesam:title"
    title=$REPLY
    if [ -z "$title" ]; then
        echo ""
    else
        echo "${title:0:15}..." # Limit the output to 50 characters
    fi
    ;;
--artist)
    get_metadata "xesam:artist"
    artist=$REPLY
    if [ -z "$artist" ]; then
        echo ""
    else
        echo "${artist:0:20}" #mit the output to 50 characters
    fi
    ;;
--position)
    position=$(get_position)
    get_metadata "mpris:length"
    length=$REPLY
    if [ -z "$position" ] || [ -z "$length" ]; then
        echo ""
    else
        position_formatted=$(convert_position "$position")
        length_formatted=$(convert_length "$length")
        echo "$position_formatted/$length_formatted"
    fi
    ;;
--length)
    get_metadata "mpris:length"
    length=$REPLY
    if [ -z "$length" ]; then
        echo ""
    else
        convert_length "$length"
    fi
    ;;
--status)
    status=$(exec playerctl status 2>/dev/null)
    if [[ $status == "Playing" ]]; then
        echo "⏸"
    elif [[ $status == "Paused" ]]; then
        echo "▶"
    else
        echo ""
    fi
    ;;
--album)
    album=$(playerctl metadata --format "{{ xesam:album }}" 2>/dev/null)
    if [[ -n $album ]]; then
        echo "$album"
    else
        status=$(playerctl status 2>/dev/null)
        if [[ -n $status ]]; then
            echo "Not album"
        else
            echo ""
        fi
    fi
    ;;
--source)
    get_source_info
    ;;
*)
    echo "Invalid option: $1"
    echo "Usage: $0 --title | --arturl | --artist | --position | --length | --album | --source"
    exit 1
    ;;
esac
