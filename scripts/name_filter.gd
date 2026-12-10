extends RefCounted
class_name NameFilter

## Username filter. NameFilter.rejection_reason(name) returns "" when the name is fine, otherwise a short message that is
## safe to show to the player ("That name isn't allowed ..."). Used by the main menu and the name dialog (so players get
## feedback), and again by Network on the host and on clients (so a modified client can't skip the check).
##
## What it catches:
##  - profanity and slurs, including leetspeak ("sh1t"), separators ("f.u.c.k"), stretched letters ("fuuuck")
##  - short words that hide inside innocent names (ass in "Assassin", cock in "Hancock") are only blocked as whole words,
##    including camelCase ("Big_Dick", "BigDick") — "bigdick" typed in lowercase will slip through, that is the trade-off
##  - impersonation ("Admin", "Moderator", "Host" ...)
##  - links / contact details, long runs of one character, names with no real letters or digits
##
## It is a blocklist, so it is never complete: grow the lists below as needed (a maintained list such as LDNOOBW is a good
## source for the slur/profanity part).

const MSG_BLOCKED := "That name isn't allowed. Please choose another."
const MSG_RESERVED := "That name is reserved. Please choose another."
const MSG_LINK := "Names can't contain links or contact details."
const MSG_REPEAT := "Please avoid long runs of the same character."
const MSG_TOO_PLAIN := "Use at least two letters or numbers."

## Digits and symbols people use in place of letters. "Soft" ones also apply when splitting a name into words.
const LEET_SOFT := {"0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "8": "b", "@": "a", "$": "s"}
const LEET_HARD := {"!": "i", "|": "i", "+": "t", "€": "e", "£": "l"}

## Blocked anywhere inside the name (spaces/symbols removed, letters may be stretched). Only words that are almost never
## part of an innocent name belong here.
const BLOCKED_SUBSTRINGS: PackedStringArray = [
	"fuck", "shit", "bitch", "cunt", "whore", "slut", "asshole", "dickhead", "cocksuck",
	"nigger", "nigga", "faggot", "retard", "tranny", "rapist", "pedophil", "paedophil",
	"hitler", "blowjob", "handjob", "jackoff", "jerkoff", "cumshot", "dildo",
]

## Blocked only as a whole word (so "Assassin", "Hancock", "Sussex", "Scrape" stay fine).
const BLOCKED_WORDS: PackedStringArray = [
	"ass", "arse", "anal", "anus", "cock", "dick", "tit", "tits", "piss", "sex", "porn", "penis", "vagina", "cum",
	"jizz", "wank", "rape", "pedo", "paedo", "nazi", "kkk", "fag", "coon", "spic", "kike", "chink", "gook",
]

## Reserved when the name contains this (squashed to letters)
const RESERVED_CONTAINS: PackedStringArray = ["admin", "moderator", "gamemaster", "official"]
## Reserved only when the whole name is this
const RESERVED_EXACT: PackedStringArray = ["mod", "host", "server", "system", "dev", "developer", "owner", "staff", "gm"]

static var _substring_patterns: Array[RegEx] = []


## "" if the name is acceptable, otherwise the message to show the player
static func rejection_reason(text: String) -> String:
	var raw := text.strip_edges()
	if _regex("[\\p{L}\\p{N}]").search_all(raw).size() < 2:
		return MSG_TOO_PLAIN
	if _looks_like_link(raw):
		return MSG_LINK
	if _regex("(.)\\1{5,}").search(raw) != null:
		return MSG_REPEAT
	var tokens := _tokens(_regex("([a-z])([A-Z])").sub(raw, "$1 $2", true)) # BigDick -> Big Dick
	var squashed := _squash(raw)
	if _is_reserved(squashed):
		return MSG_RESERVED
	if _is_blocked(squashed, tokens):
		return MSG_BLOCKED
	return ""


static func is_acceptable(text: String) -> bool:
	return rejection_reason(text).is_empty()


# --- Checks ---

static func _is_blocked(squashed: String, tokens: PackedStringArray) -> bool:
	if _substring_patterns.is_empty():
		for word in BLOCKED_SUBSTRINGS:
			var pattern := ""
			for ch in word:
				pattern += ch + "+" # f+u+c+k+ matches "fuuuck"; "nigger" needs two g's, so "Niger" stays fine
			_substring_patterns.append(_regex(pattern))
	for re in _substring_patterns:
		if re.search(squashed) != null:
			return true
	var squeeze := _regex("(.)\\1{2,}")
	for token in tokens:
		if BLOCKED_WORDS.has(token) or BLOCKED_WORDS.has(squeeze.sub(token, "$1$1", true)): # "asss" -> "ass"
			return true
	return false


static func _is_reserved(squashed: String) -> bool:
	if RESERVED_EXACT.has(squashed):
		return true
	for word in RESERVED_CONTAINS:
		if word in squashed:
			return true
	return false


static func _looks_like_link(text: String) -> bool:
	var lower := text.to_lower()
	if "http:" in lower or "https:" in lower or "www." in lower or "discord.gg" in lower:
		return true
	return _regex("\\.(com|net|org|gg|io|tv|me|ly|xyz|co|ru|cn)\\b").search(lower) != null \
			or _regex("[a-z0-9._-]+@[a-z0-9-]+\\.[a-z]{2,}").search(lower) != null


# --- Normalising ---

# Lowercase, leetspeak undone, only a-z kept: "F.u-C k" and "fvck"-style tricks collapse into one string to search
static func _squash(text: String) -> String:
	var out := ""
	for ch in text.to_lower():
		var mapped: String = LEET_SOFT.get(ch, LEET_HARD.get(ch, ch))
		if mapped >= "a" and mapped <= "z":
			out += mapped
	return out


# Words of the name: split on anything that isn't a letter (after undoing the soft leetspeak)
static func _tokens(text: String) -> PackedStringArray:
	var out := ""
	for ch in text.to_lower():
		var mapped: String = LEET_SOFT.get(ch, ch)
		out += mapped if (mapped >= "a" and mapped <= "z") else " "
	return out.split(" ", false)


static func _regex(pattern: String) -> RegEx:
	var re := RegEx.new()
	re.compile(pattern)
	return re
