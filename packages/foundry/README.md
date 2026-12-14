# Foundry package (Hedera)

Solidity contracts, Forge scripts, and tests for the Hedera EVM.

## Setup

Forge dependencies are tracked as git submodules under `packages/foundry/lib`.
Initialize them from the repo root:

```bash
git submodule update --init --recursive
```

---

## Deploy (Foundry)

From the repo root, contract deploys for this package use **`yarn foundry:deploy`** (runs `packages/foundry`’s deploy script). Inside `packages/foundry`, use **`yarn deploy`** (same entrypoint).

- **Local:** Start Anvil from the repo root, then deploy with `--network localhost` (RPC `http://127.0.0.1:8545`).

  ```bash
  yarn foundry:chain
  ```

  In another terminal (from repo root or this package):

  ```bash
  yarn foundry:deploy --network localhost
  ```

  This uses the default keystore `scaffold-hbar-default` where applicable (see `Makefile` / `parseArgs.js`).
  The deploy flow auto-creates the local `deployments/` directory before writing `deployments/<chainId>.json`.

  `yarn foundry:chain` runs plain `anvil` (chain id 31337), the local chain the frontend expects. It has no Hedera system contracts, so HTS calls such as `HtsTokenCreator.createToken` need testnet. In a clone of this repo, which keeps both packages, you can deploy to the Hardhat fork instead: start it with `yarn hardhat:chain`.

- **Hedera testnet/mainnet:** Use `yarn foundry:deploy --network hedera_testnet` (or `hedera_mainnet`). You **must** use a keystore whose address is a **Hedera-created account** (created and funded via [Hedera Portal](https://portal.hedera.com) or faucet). If you see `Requested resource not found. address '0x...'`, that address does not exist on Hedera. From the repo root, create or import one with `yarn foundry:account:generate` or `yarn foundry:account:import`, then deploy with `--keystore <name>`. For multi-contract deploys, the Makefile uses `--slow` so each transaction is confirmed before the next (avoids `WRONG_NONCE` on Hedera when both txs are in flight).

---

## Tests (Foundry)

- **`yarn test`** inside `packages/foundry` (or `forge test`) – Runs tests on a **local Anvil** chain (no Hedera fork).  
  - **HederaToken** (ERC-20) tests pass.  
  - **HtsTokenCreator** (HTS precompile) tests are **skipped** – these need a Hedera fork or live RPC.

- **`yarn test:local`** inside `packages/foundry` (or `forge test --fork-url http://127.0.0.1:8545 --chain-id 296 --ffi`) – Runs tests against whatever serves **JSON-RPC on 127.0.0.1:8545** with **chain id 296**.

  **Local setup:**

  ```bash
  yarn hardhat:chain
  ```

  Then in another terminal from the repo root:

  ```bash
  yarn foundry:test:local
  ```

  Or from this package: `yarn test:local`.

  This command attaches to the shared local JSON-RPC at `:8545`.

- **`yarn test:testnet`** inside `packages/foundry` – Fork from Hedera testnet RPC (`HEDERA_RPC_URL` or default) with [hedera-forking](https://github.com/hashgraph/hedera-forking) HTS emulation via `htsSetup()` where applicable.

- **`yarn test:mainnet`** inside `packages/foundry` – Fork from Hedera mainnet RPC (read-only / snapshot style checks).

---

## Summary

| Command             | Chain        | HederaToken | HtsTokenCreator |
| ------------------- | ------------ | ----------- | --------------- |
| `yarn test`         | Anvil        | ✅          | ⏭️ (skipped)    |
| `yarn test:local`   | Local fork\* | ✅          | ✅              |
| `yarn test:testnet` | Testnet RPC  | ✅          | ✅              |
| `yarn test:mainnet` | Mainnet RPC  | ✅          | ✅ (read-only)  |

\* Run `yarn hardhat:chain` from the repo root first.

For more on fork testing with HTS emulation, see [forking the Hedera network for local testing](https://docs.hedera.com/hedera/core-concepts/smart-contracts/forking-hedera-network-for-local-testing).
