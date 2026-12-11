// Command go-membership builds a Cosmos SDK multistore (cosmossdk.io/store rootmulti + IAVL,
// the same code a Cosmos Hub node runs), fills it with a realistic number of stores and keys,
// writes IBC v2 packet commitments for one client, commits, and exports real ICS23 membership
// proofs for them exactly as an ABCI "store/ibc/key" query with prove=true returns them.
//
// The proofs are written as ibc.core.commitment.v1.MerkleProof bytes (IAVL proof, then the
// multistore proof), with the app hash they prove against. The fixture generator puts that app
// hash into the target header, so the uc-and-membership program verifies real proofs.
package main

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"

	"cosmossdk.io/log"
	"cosmossdk.io/store/metrics"
	"cosmossdk.io/store/rootmulti"
	storetypes "cosmossdk.io/store/types"
	dbm "github.com/cosmos/cosmos-db"
)

// Store names of a Cosmos Hub v2x node (the multistore proof depth depends on their count).
var storeNames = []string{
	"acc", "bank", "staking", "mint", "distribution", "slashing", "gov", "params", "ibc",
	"upgrade", "evidence", "transfer", "feegrant", "authz", "consensus", "icacontroller",
	"icahost", "globalfee", "provider", "ratelimit", "wasm", "feemarket", "08-wasm",
	"capability", "interchainaccounts",
}

type kv struct {
	Path  []string `json:"path"` // hex: [store, key]
	Value string   `json:"value"`
	Proof string   `json:"merkle_proof"` // hex ibc.core.commitment.v1.MerkleProof
}

type output struct {
	Generator   string `json:"generator"`
	AppHash     string `json:"app_hash"`
	Version     int64  `json:"version"`
	IbcKeys     int    `json:"ibc_store_keys"`
	OtherKeys   int    `json:"keys_per_other_store"`
	ClientID    string `json:"client_id"`
	Commitments []kv   `json:"commitments"`
}

func h(tag string, i int) []byte {
	var b [8]byte
	binary.BigEndian.PutUint64(b[:], uint64(i))
	s := sha256.Sum256(append([]byte(tag), b[:]...))
	return s[:]
}

func uvarint(x int) []byte {
	var b [binary.MaxVarintLen64]byte
	n := binary.PutUvarint(b[:], uint64(x))
	return b[:n]
}

func main() {
	nIbc := flag.Int("ibc-keys", 300_000, "filler keys in the ibc store")
	nOther := flag.Int("other-keys", 2_000, "filler keys in every other store")
	nPackets := flag.Int("packets", 25, "packet commitments to prove")
	clientID := flag.String("client-id", "08-wasm-1369", "IBC v2 client id on the Hub")
	out := flag.String("o", "membership.json", "output file")
	flag.Parse()

	db := dbm.NewMemDB()
	ms := rootmulti.NewStore(db, log.NewNopLogger(), metrics.NewNoOpMetrics())
	keys := map[string]*storetypes.KVStoreKey{}
	for _, n := range storeNames {
		keys[n] = storetypes.NewKVStoreKey(n)
		ms.MountStoreWithDB(keys[n], storetypes.StoreTypeIAVL, nil)
	}
	if err := ms.LoadLatestVersion(); err != nil {
		panic(err)
	}
	for _, n := range storeNames {
		st := ms.GetKVStore(keys[n])
		cnt := *nOther
		if n == "ibc" {
			cnt = *nIbc
		}
		for i := 0; i < cnt; i++ {
			k := h(n+"/key", i)
			if n == "ibc" {
				// Mix of IBC v2 commitment / receipt / ack keys of many clients.
				k = append([]byte(fmt.Sprintf("07-tendermint-%d", i%97)), h("ibc-filler", i)[:9]...)
			}
			st.Set(k, h(n+"/value", i))
		}
	}
	ibc := ms.GetKVStore(keys["ibc"])
	var pkeys [][]byte
	for s := 1; s <= *nPackets; s++ {
		// IBC v2 packet commitment key: clientID || 0x01 || bigEndian(sequence)
		k := append([]byte(*clientID), 0x01)
		var seq [8]byte
		binary.BigEndian.PutUint64(seq[:], uint64(1_000_000+s))
		k = append(k, seq[:]...)
		ibc.Set(k, h("packet-commitment", s))
		pkeys = append(pkeys, k)
	}
	cid := ms.Commit()

	res := output{
		Generator: "cosmossdk.io/store rootmulti+IAVL, Query(/ibc/key, prove=true)",
		AppHash:   hex.EncodeToString(cid.Hash), Version: cid.Version,
		IbcKeys: *nIbc + *nPackets, OtherKeys: *nOther, ClientID: *clientID,
	}
	for _, k := range pkeys {
		q, err := ms.Query(&storetypes.RequestQuery{Path: "/ibc/key", Data: k, Height: cid.Version, Prove: true})
		if err != nil {
			panic(err)
		}
		if q.ProofOps == nil || len(q.ProofOps.Ops) != 2 {
			panic("expected iavl + multistore proof ops")
		}
		var mp []byte
		for _, op := range q.ProofOps.Ops {
			// MerkleProof { repeated ics23.CommitmentProof proofs = 1; }
			mp = append(mp, 0x0a)
			mp = append(mp, uvarint(len(op.Data))...)
			mp = append(mp, op.Data...)
		}
		res.Commitments = append(res.Commitments, kv{
			Path:  []string{hex.EncodeToString([]byte("ibc")), hex.EncodeToString(k)},
			Value: hex.EncodeToString(q.Value),
			Proof: hex.EncodeToString(mp),
		})
	}
	bz, err := json.MarshalIndent(res, "", " ")
	if err != nil {
		panic(err)
	}
	if err := os.WriteFile(*out, bz, 0o644); err != nil {
		panic(err)
	}
	fmt.Printf("wrote %s: app hash %s, %d proofs, proof size %d bytes\n", *out, res.AppHash, len(res.Commitments), len(res.Commitments[0].Proof)/2)
}
