// Command go-vectors generates test vectors for the ML-DSA-65 / Ed25519 SP1
// benchmark using CometBFT's own key types (crypto/mldsa65 and crypto/ed25519)
// and CometBFT's canonical vote sign-bytes and validator-set hashing.
//
// Everything is derived from fixed seeds, so the output is reproducible.
package main

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	"github.com/cometbft/cometbft/crypto"
	"github.com/cometbft/cometbft/crypto/ed25519"
	"github.com/cometbft/cometbft/crypto/mldsa65"
	cmtproto "github.com/cometbft/cometbft/proto/tendermint/types"
	"github.com/cometbft/cometbft/types"
)

type sigVector struct {
	PubKey    string `json:"pub_key"`
	Msg       string `json:"msg"`
	Signature string `json:"signature"`
}

type valSet struct {
	Leaves       []string `json:"leaves"`
	ExpectedHash string   `json:"expected_hash"`
}

type output struct {
	Generator     string      `json:"generator"`
	ChainID       string      `json:"chain_id"`
	MlDsa65       []sigVector `json:"ml_dsa_65"`
	Ed25519       []sigVector `json:"ed25519"`
	ValSetMlDsa65 valSet      `json:"valset_ml_dsa_65"`
	ValSetEd25519 valSet      `json:"valset_ed25519"`
}

func seed(tag string, i int) []byte {
	var b [8]byte
	binary.BigEndian.PutUint64(b[:], uint64(i))
	h := sha256.Sum256(append([]byte(tag), b[:]...))
	return h[:]
}

func main() {
	nSigs := flag.Int("sigs", 174, "number of signing validators")
	nVals := flag.Int("vals", 180, "validator set size")
	out := flag.String("o", "vectors.json", "output file")
	tmrs := flag.String("tmrs", "", "if set, only write the small tendermint-rs unit-test vector file to this path")
	flag.Parse()
	if *tmrs != "" {
		writeTmrsVectors(*tmrs)
		return
	}

	const chainID = "cosmoshub-4"
	blockHash := sha256.Sum256([]byte("block"))
	partsHash := sha256.Sum256([]byte("parts"))
	baseTime := time.Date(2026, 12, 11, 21, 0, 0, 123456789, time.UTC)

	mlKeys := make([]crypto.PrivKey, 0, *nVals)
	edKeys := make([]crypto.PrivKey, 0, *nVals)
	for i := 0; i < *nVals; i++ {
		mk, err := mldsa65.GenPrivKeyFromSeed(seed("mldsa65", i))
		if err != nil {
			panic(err)
		}
		mlKeys = append(mlKeys, mk)
		edKeys = append(edKeys, ed25519.GenPrivKeyFromSecret(seed("ed25519", i)))
	}

	res := output{Generator: "cometbft crypto/mldsa65 + crypto/ed25519, types.VoteSignBytes, ValidatorSet.Hash", ChainID: chainID}
	minLen, maxLen := 1<<30, 0
	for i := 0; i < *nSigs; i++ {
		// A realistic precommit: each validator has its own timestamp.
		vote := &cmtproto.Vote{
			Type:   cmtproto.PrecommitType,
			Height: 28_123_456,
			Round:  0,
			BlockID: cmtproto.BlockID{
				Hash:          blockHash[:],
				PartSetHeader: cmtproto.PartSetHeader{Total: 3, Hash: partsHash[:]},
			},
			Timestamp: baseTime.Add(time.Duration(i) * 7919 * time.Microsecond),
		}
		msg := types.VoteSignBytes(chainID, vote)
		if len(msg) < minLen {
			minLen = len(msg)
		}
		if len(msg) > maxLen {
			maxLen = len(msg)
		}
		for _, kv := range []struct {
			k   crypto.PrivKey
			dst *[]sigVector
		}{{mlKeys[i], &res.MlDsa65}, {edKeys[i], &res.Ed25519}} {
			sig, err := kv.k.Sign(msg)
			if err != nil {
				panic(err)
			}
			if !kv.k.PubKey().VerifySignature(msg, sig) {
				panic("self-verification failed")
			}
			*kv.dst = append(*kv.dst, sigVector{
				PubKey:    hex.EncodeToString(kv.k.PubKey().Bytes()),
				Msg:       hex.EncodeToString(msg),
				Signature: hex.EncodeToString(sig),
			})
		}
	}

	mkSet := func(keys []crypto.PrivKey) valSet {
		vals := make([]*types.Validator, len(keys))
		for i, k := range keys {
			// Distinct powers so the set order is deterministic.
			vals[i] = types.NewValidator(k.PubKey(), int64(1_000_000+i*1000))
		}
		vs := types.NewValidatorSet(vals)
		var vsOut valSet
		for _, v := range vs.Validators {
			vsOut.Leaves = append(vsOut.Leaves, hex.EncodeToString(v.Bytes()))
		}
		vsOut.ExpectedHash = hex.EncodeToString(vs.Hash())
		return vsOut
	}
	res.ValSetMlDsa65 = mkSet(mlKeys)
	res.ValSetEd25519 = mkSet(edKeys)

	bz, err := json.MarshalIndent(res, "", " ")
	if err != nil {
		panic(err)
	}
	if err := os.WriteFile(*out, bz, 0o644); err != nil {
		panic(err)
	}
	fmt.Printf("wrote %s: %d ML-DSA-65 + %d Ed25519 signatures (msg %d-%d bytes, pk %d B, sig %d B); valset %d validators, leaf %d B (ML-DSA) vs %d B (Ed25519)\n",
		*out, len(res.MlDsa65), len(res.Ed25519), minLen, maxLen,
		len(res.MlDsa65[0].PubKey)/2, len(res.MlDsa65[0].Signature)/2,
		len(res.ValSetMlDsa65.Leaves), len(res.ValSetMlDsa65.Leaves[0])/2, len(res.ValSetEd25519.Leaves[0])/2)
}
