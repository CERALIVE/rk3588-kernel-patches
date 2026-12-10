#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/scripts/preflight.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

cat >"${tmp}/git" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
calls=0
[[ ! -f "${MOCK_GIT_STATE}" ]] || read -r calls <"${MOCK_GIT_STATE}"
calls=$((calls + 1))
printf '%s\n' "${calls}" >"${MOCK_GIT_STATE}"
case "${MOCK_GIT_MODE:-ok}" in
unreachable)
	echo 'fatal: simulated kernel source connection failure' >&2
	exit 128
	;;
retry-once)
	if (( calls == 1 )); then
		echo 'fatal: simulated transient kernel source failure' >&2
		exit 128
	fi
	;;
blocking)
	exec sleep "${MOCK_BLOCK_SECONDS:-15}"
	;;
unresolvable)
	exit 0
	;;
esac
printf '%s refs/tags/v7.2^{}\n' "${MOCK_RESOLVED_COMMIT}"
EOF
chmod +x "${tmp}/git"

make_pin() {
	local dir="$1" commit="${2:-8d3ae59288f1e7d58d76558a6ee96d533bc5019f}" patchdir="${3:-patch/kernel/archive/rockchip64-7.2}" armbian_revision="${4:-pinned-revision}"
	mkdir -p "${dir}"
	cat >"${dir}/kernel-pin.env" <<EOF
KERNEL_TAG="v7.2"
KERNEL_COMMIT="${commit}"
KERNEL_PATCHDIR="${patchdir}"
KERNELSOURCE="https://example.invalid/linux.git"
ARMBIAN_BUILD_REV="${armbian_revision}"
ARMBIAN_BRANCH="bleedingedge"
EOF
	mkdir -p "${dir}/scripts"
	cp "${SCRIPT}" "${dir}/scripts/preflight.sh"
	cat >"${dir}/scripts/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
destination=""
for ((i = 1; i <= $#; i++)); do
	if [[ "${!i}" == -o ]]; then
		next=$((i + 1))
		destination="${!next}"
	fi
done
if [[ -n "${destination}" ]]; then
	case "${MOCK_ARMBIAN_MODE:-no-drift}" in
	no-drift)
		cat >"${destination}" <<'MAP'
bleedingedge)
    KERNEL_MAJOR_MINOR="7.2"
    LINUXFAMILY=rockchip64
    ;;
MAP
		;;
	drift)
		cat >"${destination}" <<'MAP'
bleedingedge)
    KERNEL_MAJOR_MINOR="7.3"
    LINUXFAMILY=rockchip64-next
    ;;
MAP
		;;
	*) : >"${destination}" ;;
	esac
fi
EOF
chmod +x "${dir}/scripts/curl"
}

run_case() {
	local name="$1" expected="$2" mode="${3:-ok}" commit="${4:-8d3ae59288f1e7d58d76558a6ee96d533bc5019f}" patchdir="${5:-patch/kernel/archive/rockchip64-7.2}" armbian_mode="${6:-no-drift}" armbian_revision="${7:-pinned-revision}" expected_output="${8:-}" lookup_timeout="${9:-}"
	local dir="${tmp}/${name}"
	local started="${SECONDS}" elapsed
	make_pin "${dir}" "${commit}" "${patchdir}" "${armbian_revision}"
	if MOCK_GIT_MODE="${mode}" MOCK_RESOLVED_COMMIT="8d3ae59288f1e7d58d76558a6ee96d533bc5019f" \
		MOCK_GIT_STATE="${dir}/git-calls" PREFLIGHT_RETRY_DELAY=0 PREFLIGHT_LOOKUP_TIMEOUT="${lookup_timeout}" \
		MOCK_ARMBIAN_MODE="${armbian_mode}" \
		PATH="${tmp}:${dir}/scripts:${PATH}" timeout 12s "${dir}/scripts/preflight.sh" >"${tmp}/${name}.out" 2>&1; then
		actual=0
	else
		actual=$?
	fi
	elapsed=$((SECONDS - started))
	printf 'CASE %s: exit %s (expected %s), %ss (bound 10s)\n' "${name}" "${actual}" "${expected}" "${elapsed}"
	[[ "${actual}" == "${expected}" ]] || {
		printf 'FAIL %s: expected exit %s, got %s\n' "${name}" "${expected}" "${actual}" >&2
		cat "${tmp}/${name}.out" >&2
		return 1
	}
	if [[ -n "${expected_output}" ]] && ! grep -Fq "${expected_output}" "${tmp}/${name}.out"; then
		printf 'FAIL %s: expected output %s\n' "${name}" "${expected_output}" >&2
		cat "${tmp}/${name}.out" >&2
		return 1
	fi
	local expected_calls=1 calls
	case "${mode}" in
	blocking)
		expected_calls=3
		if (( elapsed > 10 )); then
			printf 'FAIL %s: lookup took %ss; each attempt must be time-bounded\n' "${name}" "${elapsed}" >&2
			cat "${tmp}/${name}.out" >&2
			return 1
		fi
		if ! grep -q '^PREFLIGHT FAIL .*not verified; retry the source lookup$' "${tmp}/${name}.out" ||
			grep -Fq 'pin needs repair' "${tmp}/${name}.out"; then
			printf 'FAIL %s: timeout must advise retrying the lookup, not repairing the pin\n' "${name}" >&2
			cat "${tmp}/${name}.out" >&2
			return 1
		fi
		;;
	unreachable)
		expected_calls=3
		if ! grep -Fq 'fatal: simulated kernel source connection failure' "${tmp}/${name}.out" ||
			grep -Fq '<missing>' "${tmp}/${name}.out" ||
			grep -Fq 'PREFLIGHT OK' "${tmp}/${name}.out"; then
			printf 'FAIL %s: lookup failure must preserve stderr without a missing tag or success\n' "${name}" >&2
			cat "${tmp}/${name}.out" >&2
			return 1
		fi
		;;
	retry-once) expected_calls=2 ;;
	esac
	read -r calls <"${dir}/git-calls"
	if [[ "${calls}" != "${expected_calls}" ]]; then
		printf 'FAIL %s: expected %s lookup attempts, got %s\n' "${name}" "${expected_calls}" "${calls}" >&2
		return 1
	fi
	printf 'PASS %s\n' "${name}"
}

# Armbian mapping observations are distinct: the pinned revision agrees with
# the selected alias in one case, while a drifted revision reports 7.3 in the
# other. Neither observation can block the sovereign pin.
run_case no-drift 0 ok '' '' no-drift pinned-revision 'KERNEL_MAJOR_MINOR 7.2'
run_case drifted-upstream 0 ok '' '' drift drifted-revision 'KERNEL_MAJOR_MINOR 7.3'
# Local coordinates remain a blocking contract.
run_case inconsistent-patchdir 1 ok '' patch/kernel/archive/rockchip64-7.3
run_case unresolvable-commit 1 unresolvable '' '' no-drift pinned-revision 'v7.2 resolves to <missing>'
run_case wrong-commit 1 ok deadbeefdeadbeefdeadbeefdeadbeefdeadbeef '' no-drift pinned-revision \
	'v7.2 resolves to 8d3ae59288f1e7d58d76558a6ee96d533bc5019f from https://example.invalid/linux.git, expected deadbeefdeadbeefdeadbeefdeadbeefdeadbeef'
grep -q '^PREFLIGHT FAIL .*pin needs repair$' "${tmp}/wrong-commit.out" || {
	echo 'FAIL wrong-commit: verified mismatch must advise repairing the pin' >&2
	cat "${tmp}/wrong-commit.out" >&2
	exit 1
}

failures=0
run_case unreachable-source 1 unreachable '' '' no-drift pinned-revision \
	'remote could not be reached (unreachable)' || failures=$((failures + 1))
run_case transient-source 0 retry-once '' '' no-drift pinned-revision \
	'PREFLIGHT OK' || failures=$((failures + 1))
# A stalled transport must not hold the job open: three blocked attempts each hit
# the per-attempt deadline, so the whole loop stays under the 12 s case timeout.
run_case blocking-lookup 1 blocking '' '' no-drift pinned-revision \
	'remote could not be reached (unreachable) within 1s per attempt' 1 || failures=$((failures + 1))
(( failures == 0 )) || exit 1

# Exercise the real apply gate against a clean fake kernel tree whose v7.2 tag
# does not match the broken commit pin. The apply script must reject it before
# applying any patch.
apply_fixture="${tmp}/apply-repo"
GIT_MASTER=1 git -C "${ROOT}" worktree add --detach "${apply_fixture}" HEAD >/dev/null
cleanup_apply_fixture() { GIT_MASTER=1 git -C "${ROOT}" worktree remove --force "${apply_fixture}" >/dev/null 2>&1 || true; }
trap 'cleanup_apply_fixture; rm -rf "${tmp}"' EXIT
python3 - "${apply_fixture}/kernel-pin.env" <<'PY'
from pathlib import Path
import sys

pin = Path(sys.argv[1])
text = pin.read_text()
text = text.replace(
    'KERNEL_COMMIT="8d3ae59288f1e7d58d76558a6ee96d533bc5019f"',
    'KERNEL_COMMIT="deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"',
)
pin.write_text(text)
PY
# Keep the apply test focused on its real pin-verification path. The copied
# fixture's series/provenance checks are covered by the blocking CI jobs and
# otherwise require the published island asset before this failure is reached.
for helper in build-series.py verify-payload-parity.py verify-island-provenance.py; do
	cat >"${apply_fixture}/scripts/${helper}" <<'PY'
#!/usr/bin/env python3
raise SystemExit(0)
PY
done
fake_kernel="${tmp}/fake-kernel"
mkdir -p "${fake_kernel}"
(cd "${fake_kernel}" && GIT_MASTER=1 git init -q && GIT_MASTER=1 git config user.name test && GIT_MASTER=1 git config user.email test@example.invalid && touch placeholder && GIT_MASTER=1 git add placeholder && GIT_MASTER=1 git commit -q -m initial && GIT_MASTER=1 git tag -a v7.2 -m v7.2)
if (cd "${apply_fixture}" && scripts/apply.sh "${fake_kernel}") >"${tmp}/apply-failure.out" 2>&1; then
	echo "FAIL apply-verification-failure: apply.sh unexpectedly succeeded" >&2
	cat "${tmp}/apply-failure.out" >&2
	exit 1
fi
grep -Fq 'but kernel-pin.env pins deadbeefdeadbeefdeadbeefdeadbeefdeadbeef' "${tmp}/apply-failure.out"
echo 'PASS apply-verification-failure'
