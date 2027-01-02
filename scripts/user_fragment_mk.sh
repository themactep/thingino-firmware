#!/bin/sh
# Prints the settings of the user local.fragment files for the top Makefile.
# Same rules as Kconfig: NAME=value, "# NAME is not set", comments and empty
# lines; anything else is reported and ignored. A value is plain text, only
# $(NAME) and ${NAME} stay references as in the camera defconfigs.
# One setting per word: @S, @T and @A stand for space, tab and @.
# Usage: user_fragment_mk.sh <file>...

exec awk '
function warn(text) {
	printf "%s:%d: not a Kconfig setting, ignored: %s\n", FILENAME, FNR, text >"/dev/stderr"
}
# make syntax for plain text: $ twice, and \# with the backslashes before it doubled
function plain(s,	out, n) {
	gsub(/\$/, "$$", s)
	out = ""
	while (match(s, /\\*#/)) {
		n = RLENGTH - 1
		out = out substr(s, 1, RSTART - 1) substr(s, RSTART, n) substr(s, RSTART, n) "\\#"
		s = substr(s, RSTART + RLENGTH)
	}
	return out s
}
function value(s,	out, at, n) {
	out = ""
	while (match(s, /\$(\([A-Za-z0-9_]+\)|[{][A-Za-z0-9_]+[}])/)) {
		at = RSTART
		n = RLENGTH
		out = out plain(substr(s, 1, at - 1)) substr(s, at, n)
		s = substr(s, at + n)
	}
	return out plain(s)
}
function word(s) {
	gsub(/@/, "@A", s)
	gsub(/ /, "@S", s)
	gsub(/\t/, "@T", s)
	print s
}
{ sub(/\r$/, "") }
/^[ \t]*$/ { next }
/^# [A-Za-z0-9_]+ is not set[ \t]*$/ { word("undefine " $2); next }
/^#/ { next }
/^[A-Za-z0-9_]+=/ {
	i = index($0, "=")
	word(substr($0, 1, i) value(substr($0, i + 1)))
	next
}
{ warn($0) }
' "$@"
