#!/usr/bin/env bash
#
# hdmirx-audio-fault-qa.sh — exercise the HDMI-RX audio worker/clock lifecycle
# under lockdep.
#
# RUNS ON HARDWARE ONLY, on the non-shipping `edge-test` kernel
# (CONFIG_VIDEO_ROCKCHIP_HDMIRX_CERALIVE_TEST + PROVE_LOCKING + KASAN).
#
# TWO DISTINCT CLAIMS, and they fail differently:
#
#   1. Exercise capture open/close with a delayed worker and check lockdep.
#      Require one full second of stereo PCM on every delay cycle.
#
#   2. Verify one clock fault was consumed and reset before proving that
#      uninjected capture works again. The counter proves injection, not
#      the exact errno or the clock rate retained inside the driver.
#
# Requires a live HDMI-IN source with audio and an instrumented test kernel.
#
# Usage:
#   hdmirx-audio-fault-qa.sh [--debugfs /sys/kernel/debug/hdmirx-audio-test]
#                            [--delay-ms 1000] [--iterations 50] [--fail-clock-once]
#   hdmirx-audio-fault-qa.sh --self-test     # host-side, no hardware, no root

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/qa-common.sh
source "${HERE}/lib/qa-common.sh"
# shellcheck source=lib/qa-fixture.sh
source "${HERE}/lib/qa-fixture.sh"

# shellcheck disable=SC2034  # read by lib/qa-common.sh to pick this driver's control table
QA_DRIVER=hdmirx
QA_DEBUGFS="/sys/kernel/debug/hdmirx-audio-test"
QA_DELAY_MS=1000
QA_ITERATIONS=50
QA_FAIL_CLOCK=0

usage() { sed -n '2,/^$/p' "${BASH_SOURCE[0]}"; }

# The HDMI-RX capture card is discovered by NAME, never by card index: index 0
# is whichever card registered first and moves with the USB dongle.
qa_card_by_id() {
	local line
	while read -r line; do
		if [[ "${line}" == "$1" ]]; then
			printf '%s' "${line}"
			return 0
		fi
	done < <(sed -n 's/^ *[0-9]\+ \[\([^ ]*\) *\]:.*/\1/p' "$2")
	return 1
}

qa_hdmirx_card() { qa_card_by_id HDMIIN "${1:-/proc/asound/cards}"; }

qa_require_arecord() {
	command -v arecord >/dev/null 2>&1 ||
		qa_die "arecord missing: install alsa-utils on the test board and check PATH"
}

# One audio-domain cycle: open the capture PCM briefly and close it. That is the
# path that arms and then disarms the audio worker, which is what a cancel has
# to race.
qa_audio_cycle() {
	local card="$1" phase="$2" bytes rc
	bytes="$(timeout 5 arecord -q -D "plughw:CARD=${card}" -f S16_LE -r 48000 -c 2 -d 1 \
		-t raw | wc -c)"
	rc=$?
	# The worker may recover before arecord notices. Only the injected
	# attempt may report a capture error, never a timeout or missing tool.
	if [[ "${phase}" == injected && "${rc}" == 1 ]]; then
		qa_log "injected: arecord rc=${rc} bytes=${bytes}; checking fault counter"
	elif (( rc != 0 || bytes != 48000 * 2 * 2 )); then
		qa_fail "${phase}: arecord rc=${rc} bytes=${bytes}, expected 192000; check HDMI-IN audio"
		return 1
	else
		qa_log "${phase}: captured ${bytes} bytes"
	fi
}

run_delay_case() {
	local card="$1" mark i before="${QA_FAILURES}"
	mark="$(qa_dmesg_mark)"

	qa_arm delay_worker_ms "${QA_DELAY_MS}" || return 1

	for (( i = 0; i < QA_ITERATIONS; i++ )); do
		qa_audio_cycle "${card}" "delay $((i + 1))" || break
	done

	qa_assert_consumed
	qa_assert_no_sanitizer_report "${mark}" "audio-delay"
	(( QA_FAILURES == before )) || return 1
	qa_log "ok ${QA_ITERATIONS} audio arm/cancel cycles with a delayed worker, lockdep clean"
}

run_clock_case() {
	local card="$1" mark before="${QA_FAILURES}"
	mark="$(qa_dmesg_mark)"

	qa_arm fail_clk_set_rate_once 1 || return 1
	qa_audio_cycle "${card}" injected
	qa_assert_consumed

	# The recovery leg is the half that proves the driver kept a coherent
	# state rather than merely returned an error: a subsequent, uninjected
	# rate update has to succeed.
	if (( QA_FAILURES == before )); then
		qa_audio_cycle "${card}" recovery
		qa_assert_consumed
	fi
	qa_assert_eq "0" "$(qa_read_knob fail_clk_set_rate_once)" "fail_clk_set_rate_once still reset"
	qa_assert_no_sanitizer_report "${mark}" "audio-clock-failure"
	(( QA_FAILURES == before )) || return 1
	qa_log "ok injected clock fault consumed, then capture recovered"
}

test_capture_cases() (
	local scenario expected result leg
	QA_DMESG_CMD=(cat /dev/null)
	QA_ITERATIONS=1
	# Replace the whole timeout command, never opening a host PCM.
	timeout() {
		[[ "$1 $2 $3 $4 $5" == "5 arecord -q -D plughw:CARD=HDMIIN" ]] || return 127
		if qa_fixture_consume "${QA_DEBUGFS}" hdmirx fail_clk_set_rate_once; then
			[[ "${scenario}" == timeout ]] && return 124
			return 1
		fi
		qa_fixture_consume "${QA_DEBUGFS}" hdmirx delay_worker_ms || :
		case "${scenario}" in
			timeout) return 124 ;;
			empty) return 0 ;;
			short) printf 'abcd' ;;
			error) head -c 192000 /dev/zero; return 1 ;;
			*) head -c 192000 /dev/zero ;;
		esac
	}
	for scenario in full empty short error timeout; do
		for leg in delay clock; do
			QA_FAILURES=0
			qa_fixture_make "${QA_DEBUGFS}" hdmirx
			expected=1
			[[ "${scenario}" == full ]] && expected=0
			if [[ "${leg}" == delay ]]; then
				run_delay_case HDMIIN
			else
				run_clock_case HDMIIN
			fi >/dev/null 2>&1
			result=$?
			if (( result != expected || (QA_FAILURES > 0) != expected )); then
				printf '  FAIL %s capture: %s rc=%s failures=%s\n' "${leg}" "${scenario}" "${result}" "${QA_FAILURES}" >&2
				return 1
			fi
		done
	done
	printf '  ok  injected capture error allowed only before successful recovery; short, empty and failed captures rejected\n'
)

run_self_test() {
	local rc=0 work knob

	work="$(mktemp -d)" || return 1
	QA_DEBUGFS="${work}/hdmirx-audio-test"
	qa_fixture_make "${QA_DEBUGFS}" hdmirx

	# This driver names its counters WITHOUT the `_once` that rkvenc keeps,
	# and assuming one convention for both is what cost a board session. The
	# names come from the shared table, which is cross-checked against the
	# driver sources, and the fixture is built from that same table.
	QA_FAILURES=0
	qa_verify_controls_against_patches "${HERE}/.." >/dev/null 2>&1
	case $? in
		0) printf '  ok  the fault-control table matches the driver sources in patches/\n' ;;
		77) printf '  WARN legacy instrumentation patches unavailable; no driver-source cross-check\n' >&2 ;;
		*) printf '  FAIL the fault-control table disagrees with the driver sources\n' >&2; rc=1 ;;
	esac

	if [[ "$(qa_counter_for fail_clk_set_rate_once)" == fail_clk_set_rate_consumed \
		&& "$(qa_counter_for delay_worker_ms)" == delay_worker_consumed ]]; then
		printf '  ok  the HDMI-RX counters are the driver'\''s own names\n'
	else
		printf '  FAIL the HDMI-RX counter names drifted\n' >&2; rc=1
	fi

	for knob in fail_clk_set_rate_once delay_worker_ms; do
		QA_FAILURES=0
		qa_arm "${knob}" 1 >/dev/null 2>&1
		qa_fixture_consume "${QA_DEBUGFS}" hdmirx "${knob}"
		qa_assert_consumed >/dev/null 2>&1
		if (( QA_FAILURES == 0 )); then
			printf '  ok  fixture: %s arms, fires once and auto-resets\n' "${knob}"
		else
			printf '  FAIL fixture: %s did not pass a clean cycle\n' "${knob}" >&2; rc=1
		fi
	done

	QA_FAILURES=0
	qa_arm fail_clk_set_rate_once 1 >/dev/null 2>&1
	qa_assert_consumed >/dev/null 2>&1
	if (( QA_FAILURES > 0 )); then
		printf '  ok  an ignored clock knob is reported as a FAILURE\n'
	else
		printf '  FAIL an ignored clock knob passed\n' >&2; rc=1
	fi

	QA_FAILURES=0
	printf '0\n' >"${QA_DEBUGFS}/fail_clk_set_rate_once"
	qa_arm fail_clk_set_rate_once 1 >/dev/null 2>&1
	qa_fixture_consume_twice "${QA_DEBUGFS}" hdmirx fail_clk_set_rate_once
	qa_assert_consumed >/dev/null 2>&1
	if (( QA_FAILURES > 0 )); then
		printf '  ok  a counter that moved twice is reported as a FAILURE\n'
	else
		printf '  FAIL a double-consumed knob passed\n' >&2; rc=1
	fi

	# The same set -u trap that aborted the rkvenc run mid-case lives in the
	# shared library, so it is asserted from this harness too.
	if bash -c '
		set -Eeuo pipefail
		source "'"${HERE}"'/lib/qa-common.sh"
		QA_DRIVER=hdmirx
		QA_DEBUGFS="'"${work}"'/absent"
		qa_arm fail_clk_set_rate_once 1 >/dev/null 2>&1 || true
		qa_assert_consumed >/dev/null 2>&1 || true
		printf reached
	' 2>/dev/null | grep -q reached; then
		printf '  ok  an unreadable knob does not abort the harness under set -u\n'
	else
		printf '  FAIL an unreadable knob still aborts under set -u\n' >&2; rc=1
	fi

	# Card discovery must be by NAME. A fixture whose hdmirx card is NOT index
	# 0 is the whole point: an index-based lookup would pick the wrong card.
	local fake_proc="${work}/cards"
	cat >"${fake_proc}" <<'EOF'
 0 [Dongle         ]: USB-Audio - USB dongle
 1 [rockchiphdmirx ]: simple-card - hdmirx-sound
EOF
	local card
	card="$(qa_card_by_id rockchiphdmirx "${fake_proc}")"
	if [[ "${card}" == "rockchiphdmirx" ]]; then
		printf '  ok  the HDMI-RX card is discovered by NAME, not by index 0\n'
	else
		printf '  FAIL card discovery: got "%s"\n' "${card}" >&2; rc=1
	fi

	printf ' 2 [HDMIIN2        ]: USB-Audio - HDMIIN\n' >>"${fake_proc}"
	if qa_hdmirx_card "${fake_proc}"; then
		printf '  FAIL selected a lookalike HDMIIN card\n' >&2; rc=1
	fi
	printf '10 [HDMIIN         ]: simple-card - RK3588 HDMI-IN\n' >>"${fake_proc}"
	if card="$(qa_hdmirx_card "${fake_proc}")" && [[ "${card}" == HDMIIN ]]; then
		printf '  ok  exact HDMIIN selected after lookalikes\n'
	else
		printf '  FAIL exact HDMIIN discovery: got "%s"\n' "${card}" >&2; rc=1
	fi
	local diagnostic
	if diagnostic="$(PATH="${work}" qa_require_arecord 2>&1)" ||
		[[ "${diagnostic}" != *arecord*alsa-utils* ]]; then
		printf '  FAIL missing arecord did not identify alsa-utils\n' >&2; rc=1
	fi
	test_capture_cases || rc=1
	rm -rf "${work}"
	(( rc == 0 )) && printf 'RESULT=PASS case=self-test\n'
	return "${rc}"
}

main() {
	local self_test=0

	while (( $# )); do
		case "$1" in
			--debugfs)      QA_DEBUGFS="${2:-}"; shift 2 ;;
			--debugfs=*)    QA_DEBUGFS="${1#--debugfs=}"; shift ;;
			--delay-ms)     QA_DELAY_MS="${2:-}"; shift 2 ;;
			--delay-ms=*)   QA_DELAY_MS="${1#--delay-ms=}"; shift ;;
			--iterations)   QA_ITERATIONS="${2:-}"; shift 2 ;;
			--iterations=*) QA_ITERATIONS="${1#--iterations=}"; shift ;;
			--fail-clock-once) QA_FAIL_CLOCK=1; shift ;;
			--self-test)    self_test=1; shift ;;
			-h|--help)      usage; return 0 ;;
			*) usage >&2; qa_die "unknown argument: $1" ;;
		esac
	done

	(( self_test )) && { run_self_test; return $?; }

	qa_require_arecord
	[[ -d "${QA_DEBUGFS}" ]] \
		|| qa_die "${QA_DEBUGFS} missing: check debugfs and HDMI-RX test hooks on the test kernel"
	qa_require_cmd dmesg timeout wc
	[[ "${QA_ITERATIONS}" =~ ^[1-9][0-9]*$ ]] || qa_die "iterations must be positive"

	local card
	card="$(qa_hdmirx_card)" \
		|| qa_die "no HDMIIN ALSA card in /proc/asound/cards; check RK3588 HDMI-IN device tree and driver"
	qa_log "HDMI-RX capture card: ${card}"

	run_delay_case "${card}"
	(( QA_FAIL_CLOCK && QA_FAILURES == 0 )) && run_clock_case "${card}"

	qa_result "hdmirx-audio" "card=${card}" "delay_ms=${QA_DELAY_MS}" \
		"iterations=${QA_ITERATIONS}"
}

main "$@"
