# Scaffold-HBAR

A Hedera-ready monorepo for building dApps with Next.js, Hardhat or Foundry, and Hedera networks (testnet, mainnet, local fork).

The full product guide — templates, CLI flags, npm vs Yarn, deploy, and verify — lives in [Scaffold HBAR on Hedera docs](https://docs.hedera.com/solutions/tools/scaffold-hbar/index). This README is for people landing on the repo: create a project, or clone `main` and run it.

## Create a project

```bash
npx scaffold-hbar@latest
```

The CLI fetches starter templates from this repo's `templates/*` branches.

`npm create scaffold-hbar@latest` runs the same CLI. Prefer `npx`: with `npm create` you must put `--` before any flags — `npm create scaffold-hbar@latest my-app -- --template org/repo` — or npm swallows them as its own config, leaving `org/repo` behind as a stray argument, and the CLI runs as if you had passed nothing.

> Installing `create-scaffold-hbar` directly is the old route and will be deprecated — use `scaffold-hbar`.

## Work from this repository

`main` is the forkable baseline. Clone-and-run uses Yarn workspaces. Apps created with the CLI can use Yarn (default) or npm; see the [docs](https://docs.hedera.com/solutions/tools/scaffold-hbar/index).

### Prerequisites

- [Node.js](https://nodejs.org/) ≥ 22.23.4 and < 23 (see `.nvmrc`)
- [Git](https://git-scm.com/) with `user.name` and `user.email` configured
- [Yarn](https://yarnpkg.com/) (default; required if you clone this repo) or npm if you scaffolded with the CLI. For Yarn, install via Corepack:
  ```bash
  corepack enable && corepack prepare yarn@stable --activate
  ```
- **If using Foundry:** [Foundry](https://book.getfoundry.sh/getting-started/installation) (`forge`, `cast`, `anvil`)

### Quick start

```bash
yarn install
```

**Hardhat**: a local node forked from Hedera testnet.

```bash
# Terminal 1: local Hedera-forked node on 8545
yarn hardhat:chain

# Terminal 2: deploy to it, then start the app
yarn hardhat:deploy --network localhost
yarn next:dev
```

**Foundry**: plain Anvil, with no Hedera fork, so the HTS sample (`HtsTokenCreator`) only works on testnet.

```bash
# Terminal 1: Anvil on 8545
yarn foundry:chain

# Terminal 2: deploy to it, then start the app
yarn foundry:deploy --network localhost
yarn next:dev
```

Open [http://localhost:3000](http://localhost:3000) and use the **Debug Contracts** page.

`yarn hardhat:deploy` without `--network localhost` targets the in-process `hardhat` network, not the long-running fork. Local Hardhat and Foundry workflows are in [`packages/hardhat/README.md`](packages/hardhat/README.md) and [`packages/foundry/README.md`](packages/foundry/README.md). Deploy and verify on testnet/mainnet: [Hedera docs](https://docs.hedera.com/solutions/tools/scaffold-hbar/index#deploying-to-testnet).

## Project layout

- **packages/hardhat** — Hardhat config, contracts, `deploy/` scripts, tests
- **packages/foundry** — Forge config, contracts, `script/` deploy scripts, tests
- **packages/nextjs** — Next.js app, RainbowKit, wagmi, scaffold config

Network and RPC URLs are in `packages/hardhat/hardhat.config.ts` and `packages/foundry/foundry.toml` respectively.

## Links

- [Scaffold HBAR docs](https://docs.hedera.com/solutions/tools/scaffold-hbar/index)
- [scaffold-hbar](https://github.com/hedera-dev/create-scaffold-hbar) — CLI
- [Hedera Portal faucet](https://portal.hedera.com/faucet)
- [HashScan](https://hashscan.io/)

