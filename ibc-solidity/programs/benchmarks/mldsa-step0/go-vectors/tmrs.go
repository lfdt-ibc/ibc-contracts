package main

import (
	"encoding/hex"
	"encoding/json"
	"os"
	"time"

	"github.com/cometbft/cometbft/crypto/mldsa65"
	ce "github.com/cometbft/cometbft/crypto/encoding"
	cmtjson "github.com/cometbft/cometbft/libs/json"
	cmtproto "github.com/cometbft/cometbft/proto/tendermint/types"
	"github.com/cometbft/cometbft/types"
)

// writeTmrsVectors writes a small CometBFT-generated vector file for tendermint-rs's ML-DSA-65
// unit tests: validator JSON, addresses, proto encodings, the validator-set hash and two
// signed precommits.
func writeTmrsVectors(path string) {
	type val struct {
		Address        string          `json:"address"`
		PubKey         string          `json:"pub_key"`
		VotingPower    int64           `json:"voting_power"`
		CometJSON      json.RawMessage `json:"cometbft_json"`
		PubKeyJSON     json.RawMessage `json:"pub_key_json"`
		PubKeyProto    string          `json:"pub_key_proto"`
		SimpleValProto string          `json:"simple_validator_proto"`
	}
	type vote struct {
		PubKey    string `json:"pub_key"`
		SignBytes string `json:"sign_bytes"`
		Signature string `json:"signature"`
	}
	out := struct {
		Validators []val  `json:"validators"`
		SetHash    string `json:"validator_set_hash"`
		Votes      []vote `json:"votes"`
	}{}
	vals := []*types.Validator{}
	keys := []mldsa65.PrivKey{}
	for i := 0; i < 4; i++ {
		k, err := mldsa65.GenPrivKeyFromSeed(seed("tmrs-mldsa65", i))
		if err != nil {
			panic(err)
		}
		keys = append(keys, k)
		vals = append(vals, types.NewValidator(k.PubKey(), int64(10+i)))
	}
	vs := types.NewValidatorSet(vals)
	for _, v := range vs.Validators {
		cj, err := cmtjson.Marshal(v)
		if err != nil {
			panic(err)
		}
		pj, err := cmtjson.Marshal(v.PubKey)
		if err != nil {
			panic(err)
		}
		pp, err := ce.PubKeyToProto(v.PubKey)
		if err != nil {
			panic(err)
		}
		ppb, err := pp.Marshal()
		if err != nil {
			panic(err)
		}
		out.Validators = append(out.Validators, val{
			Address:        hex.EncodeToString(v.Address),
			PubKey:         hex.EncodeToString(v.PubKey.Bytes()),
			VotingPower:    v.VotingPower,
			CometJSON:      cj,
			PubKeyJSON:     pj,
			PubKeyProto:    hex.EncodeToString(ppb),
			SimpleValProto: hex.EncodeToString(v.Bytes()),
		})
	}
	out.SetHash = hex.EncodeToString(vs.Hash())
	for i := 0; i < 2; i++ {
		v := &cmtproto.Vote{
			Type:      cmtproto.PrecommitType,
			Height:    7,
			Timestamp: time.Date(2026, 1, 2, 3, 4, 5, 6, time.UTC),
		}
		msg := types.VoteSignBytes("test-chain", v)
		sig, err := keys[i].Sign(msg)
		if err != nil {
			panic(err)
		}
		out.Votes = append(out.Votes, vote{hex.EncodeToString(keys[i].PubKey().Bytes()), hex.EncodeToString(msg), hex.EncodeToString(sig)})
	}
	bz, err := json.MarshalIndent(out, "", " ")
	if err != nil {
		panic(err)
	}
	if err := os.WriteFile(path, bz, 0o644); err != nil {
		panic(err)
	}
}
