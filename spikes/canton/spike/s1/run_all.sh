#!/usr/bin/env bash
# S1 end to end, from scratch: deterministic Besu-side deployment address -> Canton 3.8.1 run (fresh DBs, DAR, synchronizer)
# with honest sends and core+X collusion forgeries -> route-A extraction on the relayer -> fixtures -> Foundry tests
# with the real ICS26Router + ICS27GMP + IFT token and one Canton light client per approach.
set -uo pipefail
cd "$(dirname "$0")"
export PATH=$HOME/.foundry/bin:$HOME/.dpm/bin:$PATH
[ -d deps/node_modules/@openzeppelin/contracts-upgradeable ] || (cd deps && npm install --ignore-scripts --no-audit --no-fund >/dev/null)
[ -d foundry/lib/forge-std ] || git clone -q --depth 1 https://github.com/foundry-rs/forge-std foundry/lib/forge-std   # not committed
export IFT_ADDRESS=$(cd foundry && forge test --match-test test_printIftAddress -vv 2>/dev/null | awk '/IFT_ADDRESS/{print $2}')
echo "IFT token on Besu (deterministic): $IFT_ADDRESS"
lib/run_canton.sh || { echo "canton run failed; see out/console.out"; exit 1; }
echo "== fixtures"
for c in honest honest_bound bound_x_self forgery_c0 forgery_c1; do python3 -I lib/build_fixture.py out/$c foundry/test/fixtures/$c.json || exit 1; done
echo "== Foundry (router -> Canton client -> GMP -> IFT)"
(cd foundry && forge test -vv 2>&1 | grep -E "PASS|FAIL|accepted|gas, proof|Suite")
