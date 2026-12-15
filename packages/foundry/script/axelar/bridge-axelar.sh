#!/usr/bin/env bash
# cwd = packages/foundry

set -euo pipefail

# cast send exits 0 even when the transaction reverts, so check the receipt and stop on a failure.
cast_send() {
	local receipt
	receipt=$(cast send "$@")
	printf '%s\n' "${receipt}"
	# Matches the text receipt (status   1 (success)) and the --json one ("status":"0x1")
	if ! grep -Eq '^status[[:space:]]+1 |"status":"0x1"' <<<"${receipt}"; then
		echo "Transaction failed: see the receipt above" >&2
		exit 1
	fi
}

if [[ -f .env ]]; then
	set -a
	# shellcheck disable=SC1091
	source .env
	set +a
fi

if [[ -f scripts-js/syncBridgeConfig.js ]]; then
	eval "$(node scripts-js/syncBridgeConfig.js env axelar)"
fi

# Token defaults
TOKEN_NAME="${AXELAR_TOKEN_NAME:-BridgeToken}"
TOKEN_SYMBOL="${AXELAR_TOKEN_SYMBOL:-BTK}"
TOKEN_DECIMALS="${AXELAR_TOKEN_DECIMALS:-8}"

# Hedera transaction settings
HEDERA_DEPLOY_GAS_LIMIT="${HEDERA_DEPLOY_GAS_LIMIT:-15000000}"
HEDERA_TRANSFER_GAS_LIMIT="${HEDERA_TRANSFER_GAS_LIMIT:-${HEDERA_DEPLOY_GAS_LIMIT}}"

# Axelar ITS contracts and fees
INTERCHAIN_TOKEN_SERVICE="${INTERCHAIN_TOKEN_SERVICE:-0xB5FB4BE02232B1bBA4dC8f81dc24C26980dE9e3C}"
INTERCHAIN_TOKEN_FACTORY="${INTERCHAIN_TOKEN_FACTORY:-0x83a93500d23Fbc3e82B410aD07A6a9F7A0670D66}"
GAS_SERVICE="${AXELAR_GAS_SERVICE:-${GAS_SERVICE:-0xbE406F0189A0B4cf3A05C286473D23791Dd44Cc6}}"
GAS_VALUE_ITS="${GAS_VALUE_ITS:-0.0001ether}"
NATIVE_FEE_ITS="${NATIVE_FEE_ITS:-0.001ether}"

# Hedera source-chain transfers need Hedera-aware native value scaling.
# gasValue is passed through Axelar ITS/GasService as tinybar-style units, while
# JSON-RPC msg.value is 18-decimal wei-style HBAR.
HEDERA_SEND_GAS_VALUE_ITS="${HEDERA_SEND_GAS_VALUE_ITS:-2500000000}" # 25 HBAR in tinybar units
HEDERA_SEND_NATIVE_FEE_ITS="${HEDERA_SEND_NATIVE_FEE_ITS:-25000000000000000000}" # 25 HBAR in wei-style units
HEDERA_REMOTE_DEPLOY_GAS_VALUE_ITS="${HEDERA_REMOTE_DEPLOY_GAS_VALUE_ITS:-5000000000}" # 50 HBAR in tinybar units
HEDERA_REMOTE_DEPLOY_NATIVE_FEE_ITS="${HEDERA_REMOTE_DEPLOY_NATIVE_FEE_ITS:-50000000000000000000}" # 50 HBAR in wei-style units
HEDERA_ADD_GAS_NATIVE_FEE="${HEDERA_ADD_GAS_NATIVE_FEE:-${HEDERA_SEND_NATIVE_FEE_ITS}}"

# Token manager defaults
NATIVE_INTERCHAIN_TOKEN_TYPE="${NATIVE_INTERCHAIN_TOKEN_TYPE:-0}"
SEPOLIA_REMOTE_DESTINATION_CHAIN="${SEPOLIA_REMOTE_DESTINATION_CHAIN:-ethereum-sepolia}"
ZERO_ADDRESS="0x0000000000000000000000000000000000000000"
HEDERA_HTS_MAX_MINT_AMOUNT="9223372036854775807"

ensure_eoa() {
	[[ -n "${EOA:-}" ]] || EOA=$(cast wallet address --account "${ACCOUNT:?set ACCOUNT or EOA in .env}")
}

ensure_amount() {
	[[ -n "${AMOUNT:-}" ]] || { echo "[AXELAR] AMOUNT is required" >&2; exit 1; }
}

ensure_hedera_hts_amount() {
	ensure_amount
	node -e '
const amount = BigInt(process.argv[1]);
const max = BigInt(process.argv[2]);
if (amount > max) {
  console.error(`[AXELAR] Hedera HTS mint amount exceeds int64 max (${max.toString()} raw units).`);
  console.error(`[AXELAR] Current token decimals: ${process.argv[3]}. Lower AXELAR_TOKEN_DECIMALS for new deployments or mint a smaller amount.`);
  process.exit(1);
}
' "${AMOUNT}" "${HEDERA_HTS_MAX_MINT_AMOUNT}" "${TOKEN_DECIMALS}"
}

record_bridge_state() {
	node scripts-js/syncBridgeConfig.js record axelar "$@"
}

read_salt() {
	if [[ -f script/axelar/.salt ]]; then
		SALT="$(tr -d '[:space:]' < script/axelar/.salt)"
	fi
}

read_token_id() {
	if [[ -f script/axelar/.tokenid ]]; then
		TOKEN_ID="$(tr -d '[:space:]' < script/axelar/.tokenid)"
	fi
}

ensure_native_salt() {
	ensure_eoa
	read_salt
	if [[ -z "${SALT:-}" ]]; then
		SALT=$(cast keccak "axelar-hedera-its-salt:v1:${EOA}:${TOKEN_NAME}:${TOKEN_SYMBOL}:${TOKEN_DECIMALS}")
	fi
	printf '%s\n' "${SALT}" > script/axelar/.salt
}

ensure_token_id() {
	read_token_id
	[[ -n "${TOKEN_ID:-}" ]] || { echo "[AXELAR] TOKEN_ID is required; run deploy-hedera first or set TOKEN_ID" >&2; exit 1; }
}

uint_value() {
	printf '%s\n' "$1" | sed 's/[[:space:]].*$//'
}

tinybars_to_wei_style() {
	local tinybars
	tinybars="$(uint_value "$1")"
	node -e 'console.log((BigInt(process.argv[1]) * 10000000000n).toString())' "${tinybars}"
}

lowercase() {
	printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

hedera_gas_price() {
	cast gas-price --rpc-url hedera_testnet
}

hedera_its_call() {
	cast call "${INTERCHAIN_TOKEN_SERVICE}" "$@" --rpc-url hedera_testnet
}

resolve_token_id_from_factory() {
	ensure_eoa
	ensure_native_salt
	cast call "${INTERCHAIN_TOKEN_FACTORY}" "interchainTokenId(address,bytes32)(bytes32)" "${EOA}" "${SALT}" --rpc-url hedera_testnet
}

resolve_token_manager() {
	local rpc_url=$1
	local token_id=$2
	cast call "${INTERCHAIN_TOKEN_SERVICE}" "tokenManagerAddress(bytes32)(address)" "${token_id}" --rpc-url "${rpc_url}"
}

resolve_registered_token() {
	local rpc_url=$1
	local token_id=$2
	cast call "${INTERCHAIN_TOKEN_SERVICE}" "registeredTokenAddress(bytes32)(address)" "${token_id}" --rpc-url "${rpc_url}"
}

resolve_hedera_approval_spender() {
	local token_id=$1
	local token_manager implementation_type
	token_manager="$(resolve_token_manager hedera_testnet "${token_id}")"
	implementation_type="$(cast call "${token_manager}" "implementationType()(uint256)" --rpc-url hedera_testnet)"
	if [[ "${implementation_type}" == "${NATIVE_INTERCHAIN_TOKEN_TYPE}" ]]; then
		printf '%s\n' "${token_manager}"
	else
		printf '%s\n' "${INTERCHAIN_TOKEN_SERVICE}"
	fi
}

safe_resolve_token_manager() {
	resolve_token_manager "$@" 2>/dev/null || printf '<unavailable>'
}

safe_resolve_registered_token() {
	resolve_registered_token "$@" 2>/dev/null || printf '<unavailable>'
}

safe_resolve_hedera_approval_spender() {
	resolve_hedera_approval_spender "$@" 2>/dev/null || printf '<unavailable>'
}

has_code() {
	local rpc_url=$1
	local address=$2
	[[ "$(cast code "${address}" --rpc-url "${rpc_url}")" != "0x" ]]
}

fund_whbar_hedera() {
	ensure_eoa
	echo "[AXELAR] Funding WHBAR allowance for Hedera ITS token creation"
	local price whbar deposit_value allowance gas_price
	price="$(uint_value "${HEDERA_TOKEN_CREATION_PRICE_TINYBARS:-$(hedera_its_call "tokenCreationPriceTinybars()(uint256)")}")"
	whbar="${HEDERA_WHBAR_ADDRESS:-$(hedera_its_call "whbarAddress()(address)")}"
	deposit_value="${HEDERA_WHBAR_DEPOSIT_VALUE:-$(tinybars_to_wei_style "${price}")}"
	allowance="$(uint_value "${HEDERA_WHBAR_ALLOWANCE:-${price}}")"
	gas_price=$(hedera_gas_price)
	echo "[AXELAR] WHBAR: ${whbar}"
	echo "[AXELAR] token creation price (tinybars): ${price}"
	echo "[AXELAR] deposit msg.value (wei-style HBAR): ${deposit_value}"
	cast_send "${whbar}" "deposit()" \
		--value "${deposit_value}" \
		--rpc-url hedera_testnet \
		--gas-price "${HEDERA_GAS_PRICE_WEI:-${gas_price}}" \
		--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
		--account "${ACCOUNT}" \
		--legacy
	cast_send "${whbar}" "approve(address,uint256)" "${INTERCHAIN_TOKEN_FACTORY}" "${allowance}" \
		--rpc-url hedera_testnet \
		--gas-price "${HEDERA_GAS_PRICE_WEI:-${gas_price}}" \
		--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
		--account "${ACCOUNT}" \
		--legacy
	record_bridge_state hedera whbar="${whbar}" tokenCreationPrice="${price}" gasLimit="${HEDERA_DEPLOY_GAS_LIMIT}"
}

deploy_hedera_its() {
	ensure_eoa
	ensure_native_salt
	local minter="${HEDERA_ITS_MINTER:-${EOA}}"
	local gas_price token_id token_manager token_address approval_spender whbar price
	echo "[AXELAR] Deploying Hedera-native ITS HTS token ${TOKEN_NAME} ${TOKEN_SYMBOL}"
	token_id="$(resolve_token_id_from_factory)"
	token_manager="$(resolve_token_manager hedera_testnet "${token_id}")"
	if has_code hedera_testnet "${token_manager}"; then
		token_address="$(resolve_registered_token hedera_testnet "${token_id}")"
		approval_spender="$(resolve_hedera_approval_spender "${token_id}")"
		printf '%s\n' "${token_id}" > script/axelar/.tokenid
		record_bridge_state hedera bridgeToken="${token_address}" tokenManager="${token_manager}" approvalSpender="${approval_spender}" gasLimit="${HEDERA_DEPLOY_GAS_LIMIT}"
		record_bridge_state route tokenId="${token_id}" salt="${SALT}" interchainTokenService="${INTERCHAIN_TOKEN_SERVICE}" gasValue="${GAS_VALUE_ITS}" nativeFee="${NATIVE_FEE_ITS}" hederaGasValue="${HEDERA_SEND_GAS_VALUE_ITS}" hederaNativeFee="${HEDERA_SEND_NATIVE_FEE_ITS}" hederaRemoteDeployGasValue="${HEDERA_REMOTE_DEPLOY_GAS_VALUE_ITS}" hederaRemoteDeployNativeFee="${HEDERA_REMOTE_DEPLOY_NATIVE_FEE_ITS}"
		echo "[AXELAR] Hedera native token already deployed"
		echo "[AXELAR] Hedera tokenId: ${token_id}"
		echo "[AXELAR] Hedera token manager: ${token_manager}"
		echo "[AXELAR] Hedera approval spender: ${approval_spender}"
		echo "[AXELAR] Hedera registered HTS token: ${token_address}"
		return
	fi
	if [[ "${SKIP_WHBAR_FUND:-0}" != "1" ]]; then
		fund_whbar_hedera
	fi
	gas_price=$(hedera_gas_price)
	cast_send "${INTERCHAIN_TOKEN_FACTORY}" \
		"deployInterchainToken(bytes32,string,string,uint8,uint256,address)" \
		"${SALT}" \
		"${TOKEN_NAME}" \
		"${TOKEN_SYMBOL}" \
		"${TOKEN_DECIMALS}" \
		0 \
		"${minter}" \
		--rpc-url hedera_testnet \
		--gas-price "${HEDERA_GAS_PRICE_WEI:-${gas_price}}" \
		--gas-limit "${HEDERA_DEPLOY_GAS_LIMIT}" \
		--account "${ACCOUNT}" \
		--legacy
	printf '%s\n' "${token_id}" > script/axelar/.tokenid
	token_address="$(resolve_registered_token hedera_testnet "${token_id}")"
	approval_spender="$(resolve_hedera_approval_spender "${token_id}")"
	whbar="${HEDERA_WHBAR_ADDRESS:-$(hedera_its_call "whbarAddress()(address)")}"
	price="$(uint_value "${HEDERA_TOKEN_CREATION_PRICE_TINYBARS:-$(hedera_its_call "tokenCreationPriceTinybars()(uint256)")}")"
	record_bridge_state hedera bridgeToken="${token_address}" tokenManager="${token_manager}" approvalSpender="${approval_spender}" whbar="${whbar}" tokenCreationPrice="${price}" gasLimit="${HEDERA_DEPLOY_GAS_LIMIT}"
	record_bridge_state route tokenId="${token_id}" salt="${SALT}" interchainTokenService="${INTERCHAIN_TOKEN_SERVICE}" gasValue="${GAS_VALUE_ITS}" nativeFee="${NATIVE_FEE_ITS}" hederaGasValue="${HEDERA_SEND_GAS_VALUE_ITS}" hederaNativeFee="${HEDERA_SEND_NATIVE_FEE_ITS}" hederaRemoteDeployGasValue="${HEDERA_REMOTE_DEPLOY_GAS_VALUE_ITS}" hederaRemoteDeployNativeFee="${HEDERA_REMOTE_DEPLOY_NATIVE_FEE_ITS}"
	echo "[AXELAR] Hedera tokenId: ${token_id}"
	echo "[AXELAR] Hedera token manager: ${token_manager}"
	echo "[AXELAR] Hedera approval spender: ${approval_spender}"
	echo "[AXELAR] Hedera registered HTS token: ${token_address}"
}

deploy_remote_sepolia() {
	ensure_eoa
	ensure_native_salt
	local gas_price token_id local_minter remote_minter
	token_id="$(resolve_token_id_from_factory)"
	printf '%s\n' "${token_id}" > script/axelar/.tokenid
	echo "[AXELAR] Deploying remote Sepolia interchain token from Hedera"
	echo "[AXELAR] tokenId: ${token_id}"
	echo "[AXELAR] remote deploy gasValue (tinybar-style): ${HEDERA_REMOTE_DEPLOY_GAS_VALUE_ITS}"
	echo "[AXELAR] remote deploy msg.value (wei-style HBAR): ${HEDERA_REMOTE_DEPLOY_NATIVE_FEE_ITS}"
	local_minter="${HEDERA_ITS_MINTER:-${EOA}}"
	remote_minter="${SEPOLIA_REMOTE_MINTER:-${local_minter}}"
	gas_price=$(hedera_gas_price)
	if [[ "${remote_minter}" == "${ZERO_ADDRESS}" ]]; then
		cast_send "${INTERCHAIN_TOKEN_FACTORY}" \
			"deployRemoteInterchainToken(bytes32,string,uint256)" \
			"${SALT}" \
			"${SEPOLIA_REMOTE_DESTINATION_CHAIN}" \
			"${HEDERA_REMOTE_DEPLOY_GAS_VALUE_ITS}" \
			--value "${HEDERA_REMOTE_DEPLOY_NATIVE_FEE_ITS}" \
			--rpc-url hedera_testnet \
			--gas-price "${HEDERA_GAS_PRICE_WEI:-${gas_price}}" \
			--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
			--account "${ACCOUNT}" \
			--legacy
	else
		if [[ "$(lowercase "${remote_minter}")" != "$(lowercase "${local_minter}")" ]]; then
			echo "[AXELAR] SEPOLIA_REMOTE_MINTER must match HEDERA_ITS_MINTER/EOA unless remote minter approval support is added" >&2
			exit 1
		fi
		cast_send "${INTERCHAIN_TOKEN_FACTORY}" \
			"deployRemoteInterchainTokenWithMinter(bytes32,address,string,bytes,uint256)" \
			"${SALT}" \
			"${local_minter}" \
			"${SEPOLIA_REMOTE_DESTINATION_CHAIN}" \
			"0x" \
			"${HEDERA_REMOTE_DEPLOY_GAS_VALUE_ITS}" \
			--value "${HEDERA_REMOTE_DEPLOY_NATIVE_FEE_ITS}" \
			--rpc-url hedera_testnet \
			--gas-price "${HEDERA_GAS_PRICE_WEI:-${gas_price}}" \
			--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
			--account "${ACCOUNT}" \
			--legacy
	fi
	record_bridge_state route tokenId="${token_id}" salt="${SALT}" interchainTokenService="${INTERCHAIN_TOKEN_SERVICE}" gasValue="${GAS_VALUE_ITS}" nativeFee="${NATIVE_FEE_ITS}" hederaGasValue="${HEDERA_SEND_GAS_VALUE_ITS}" hederaNativeFee="${HEDERA_SEND_NATIVE_FEE_ITS}" hederaRemoteDeployGasValue="${HEDERA_REMOTE_DEPLOY_GAS_VALUE_ITS}" hederaRemoteDeployNativeFee="${HEDERA_REMOTE_DEPLOY_NATIVE_FEE_ITS}"
}

resolve_hedera_token() {
	ensure_token_id
	local token_address token_manager approval_spender whbar price
	token_address="$(resolve_registered_token hedera_testnet "${TOKEN_ID}")"
	token_manager="$(resolve_token_manager hedera_testnet "${TOKEN_ID}")"
	approval_spender="$(resolve_hedera_approval_spender "${TOKEN_ID}")"
	whbar="${HEDERA_WHBAR_ADDRESS:-$(hedera_its_call "whbarAddress()(address)")}"
	price="$(uint_value "${HEDERA_TOKEN_CREATION_PRICE_TINYBARS:-$(hedera_its_call "tokenCreationPriceTinybars()(uint256)")}")"
	record_bridge_state hedera bridgeToken="${token_address}" tokenManager="${token_manager}" approvalSpender="${approval_spender}" whbar="${whbar}" tokenCreationPrice="${price}" gasLimit="${HEDERA_DEPLOY_GAS_LIMIT}"
	echo "[AXELAR] Hedera tokenId: ${TOKEN_ID}"
	echo "[AXELAR] Hedera token manager: ${token_manager}"
	echo "[AXELAR] Hedera approval spender: ${approval_spender}"
	echo "[AXELAR] Hedera registered token: ${token_address}"
}

resolve_sepolia_token() {
	ensure_token_id
	local token_address token_manager
	token_address="$(resolve_registered_token sepolia "${TOKEN_ID}")"
	token_manager="$(resolve_token_manager sepolia "${TOKEN_ID}")"
	record_bridge_state sepolia bridgeToken="${token_address}" tokenManager="${token_manager}"
	echo "[AXELAR] Sepolia tokenId: ${TOKEN_ID}"
	echo "[AXELAR] Sepolia token manager: ${token_manager}"
	echo "[AXELAR] Sepolia registered token: ${token_address}"
}

mint_hedera() {
	ensure_eoa
	ensure_hedera_hts_amount
	ensure_token_id
	local recipient="${RECIPIENT:-${EOA}}"
	local token_address token_manager gas_price
	token_address="${HEDERA_BRIDGE_TOKEN:-$(resolve_registered_token hedera_testnet "${TOKEN_ID}")}"
	token_manager="${HEDERA_TOKEN_MANAGER:-$(resolve_token_manager hedera_testnet "${TOKEN_ID}")}"
	gas_price=$(hedera_gas_price)
	echo "[AXELAR] Minting Hedera native ITS token"
	cast_send "${token_manager}" \
		"mintToken(address,address,uint256)" "${token_address}" "${recipient}" "${AMOUNT}" \
		--rpc-url hedera_testnet \
		--gas-price "${HEDERA_GAS_PRICE_WEI:-${gas_price}}" \
		--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
		--account "${ACCOUNT}" \
		--legacy
}

mint_sepolia() {
	ensure_eoa
	ensure_amount
	ensure_token_id
	local recipient="${RECIPIENT:-${EOA}}"
	local token_address
	token_address="${SEPOLIA_BRIDGE_TOKEN:-$(resolve_registered_token sepolia "${TOKEN_ID}")}"
	echo "[AXELAR] Minting Sepolia remote ITS ERC20 token"
	cast_send "${token_address}" \
		"mint(address,uint256)" "${recipient}" "${AMOUNT}" \
		--rpc-url sepolia \
		--account "${ACCOUNT}"
}

associate_hedera() {
	ensure_eoa
	ensure_token_id
	local token_address gas_price associated
	token_address="${HEDERA_BRIDGE_TOKEN:-$(resolve_registered_token hedera_testnet "${TOKEN_ID}")}"
	associated="$(cast call "${token_address}" "isAssociated()(bool)" --from "${EOA}" --rpc-url hedera_testnet || true)"
	if [[ "${associated}" == "true" ]]; then
		echo "[AXELAR] Hedera wallet is already associated with the HTS token"
		echo "[AXELAR] wallet: ${EOA}"
		echo "[AXELAR] Hedera token: ${token_address}"
		return
	fi
	gas_price=$(hedera_gas_price)
	echo "[AXELAR] Associating wallet with Hedera HTS token"
	echo "[AXELAR] wallet: ${EOA}"
	echo "[AXELAR] Hedera token: ${token_address}"
	cast_send "${token_address}" \
		"associate()" \
		--rpc-url hedera_testnet \
		--gas-price "${HEDERA_GAS_PRICE_WEI:-${gas_price}}" \
		--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
		--account "${ACCOUNT}" \
		--legacy
}

send_from_sepolia() {
	ensure_eoa
	ensure_amount
	local recipient="${RECIPIENT:-${EOA}}"
	echo "[AXELAR] Send interchain transfer Sepolia -> Hedera"
	forge script script/axelar/SendInterchainTransfer.s.sol:SendInterchainTransfer \
		--rpc-url sepolia --account "${ACCOUNT}" --broadcast -vvv \
		--skip-simulation \
		--sender "${EOA}" --chain-id 11155111 \
		--sig "run(bytes32,string,address,uint256,uint256,uint256)" \
		0x0000000000000000000000000000000000000000000000000000000000000000 \
		"hedera" "${recipient}" "${AMOUNT}" "${GAS_VALUE_ITS}" "${NATIVE_FEE_ITS}"
}

approve_hedera() {
	ensure_amount
	read_token_id
	echo "[AXELAR] Approve Hedera token for Axelar ITS transfer"
	HEDERA_GAS_PRICE=$(cast gas-price --rpc-url hedera_testnet)
	local spender
	if [[ -n "${HEDERA_APPROVAL_SPENDER:-}" ]]; then
		spender="${HEDERA_APPROVAL_SPENDER}"
	elif [[ -n "${TOKEN_ID:-}" ]]; then
		spender="$(resolve_hedera_approval_spender "${TOKEN_ID}")"
	else
		spender="${INTERCHAIN_TOKEN_SERVICE}"
	fi
	echo "[AXELAR] approval spender: ${spender}"
	cast_send "${HEDERA_BRIDGE_TOKEN}" \
		"approve(address,uint256)" "${spender}" "${AMOUNT}" \
		--rpc-url hedera_testnet \
		--gas-price "${HEDERA_GAS_PRICE_WEI:-${HEDERA_GAS_PRICE}}" \
		--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
		--account "${ACCOUNT}" \
		--legacy
	record_bridge_state hedera approvalSpender="${spender}"
}

send_from_hedera() {
	ensure_eoa
	ensure_amount
	local recipient="${RECIPIENT:-${EOA}}"
	echo "[AXELAR] Send interchain transfer Hedera -> Sepolia"
	echo "[AXELAR] transfer gasValue (tinybar-style): ${HEDERA_SEND_GAS_VALUE_ITS}"
	echo "[AXELAR] transfer msg.value (wei-style HBAR): ${HEDERA_SEND_NATIVE_FEE_ITS}"
	ensure_token_id
	HEDERA_GAS_PRICE=$(cast gas-price --rpc-url hedera_testnet)
	cast_send "${INTERCHAIN_TOKEN_SERVICE}" \
		"interchainTransfer(bytes32,string,bytes,uint256,bytes,uint256)" \
		"${TOKEN_ID}" \
		"ethereum-sepolia" \
		"${recipient}" \
		"${AMOUNT}" \
		"0x" \
		"${HEDERA_SEND_GAS_VALUE_ITS}" \
		--value "${HEDERA_SEND_NATIVE_FEE_ITS}" \
		--rpc-url hedera_testnet \
		--gas-price "${HEDERA_GAS_PRICE_WEI:-${HEDERA_GAS_PRICE}}" \
		--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
		--account "${ACCOUNT}" \
		--legacy
}

add_gas_hedera() {
	ensure_eoa
	[[ -n "${TX_HASH:-}" ]] || { echo "[AXELAR] TX_HASH is required" >&2; exit 1; }
	[[ -n "${LOG_INDEX:-}" ]] || { echo "[AXELAR] LOG_INDEX is required" >&2; exit 1; }
	HEDERA_GAS_PRICE=$(cast gas-price --rpc-url hedera_testnet)
	echo "[AXELAR] Adding native gas for Hedera-sourced Axelar message"
	echo "[AXELAR] source tx: ${TX_HASH}"
	echo "[AXELAR] log index: ${LOG_INDEX}"
	echo "[AXELAR] msg.value (wei-style HBAR): ${HEDERA_ADD_GAS_NATIVE_FEE}"
	cast_send "${GAS_SERVICE}" \
		"addNativeGas(bytes32,uint256,address)" \
		"${TX_HASH}" \
		"${LOG_INDEX}" \
		"${EOA}" \
		--value "${HEDERA_ADD_GAS_NATIVE_FEE}" \
		--rpc-url hedera_testnet \
		--gas-price "${HEDERA_GAS_PRICE_WEI:-${HEDERA_GAS_PRICE}}" \
		--gas-limit "${HEDERA_TRANSFER_GAS_LIMIT}" \
		--account "${ACCOUNT}" \
		--legacy
}

status() {
	read_salt
	read_token_id
	echo "[AXELAR] salt: ${SALT:-<missing>}"
	echo "[AXELAR] tokenId: ${TOKEN_ID:-<missing>}"
	if [[ -n "${TOKEN_ID:-}" ]]; then
		echo "[AXELAR] Hedera token manager: $(safe_resolve_token_manager hedera_testnet "${TOKEN_ID}")"
		echo "[AXELAR] Hedera approval spender: $(safe_resolve_hedera_approval_spender "${TOKEN_ID}")"
		echo "[AXELAR] Hedera registered token: $(safe_resolve_registered_token hedera_testnet "${TOKEN_ID}")"
		echo "[AXELAR] Sepolia token manager: $(safe_resolve_token_manager sepolia "${TOKEN_ID}")"
		echo "[AXELAR] Sepolia registered token: $(safe_resolve_registered_token sepolia "${TOKEN_ID}")"
	fi
}

case "${1:-}" in
deploy-sepolia) deploy_remote_sepolia ;;
deploy-hedera) deploy_hedera_its ;;
fund-whbar-hedera) fund_whbar_hedera ;;
deploy-remote-sepolia) deploy_remote_sepolia ;;
resolve-hedera-token) resolve_hedera_token ;;
resolve-sepolia-token) resolve_sepolia_token ;;
mint-hedera) mint_hedera ;;
mint-sepolia) mint_sepolia ;;
associate-hedera) associate_hedera ;;
approve-hedera) approve_hedera ;;
send-from-sepolia) send_from_sepolia ;;
send-from-hedera) send_from_hedera ;;
add-gas-hedera) add_gas_hedera ;;
status) status ;;
"")
	echo "usage: $0 deploy-hedera | fund-whbar-hedera | deploy-remote-sepolia | resolve-hedera-token | resolve-sepolia-token | mint-hedera | mint-sepolia | associate-hedera | approve-hedera | send-from-hedera | send-from-sepolia | add-gas-hedera | status" >&2
	exit 1
	;;
*)
	echo "unknown step: $1" >&2
	exit 1
	;;
esac
echo "DONE: $1 ${2:-}"
