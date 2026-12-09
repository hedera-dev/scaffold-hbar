import { useMemo } from "react";
import { useQuery } from "@tanstack/react-query";
import { Address, decodeAbiParameters, zeroAddress } from "viem";
import { useBalance, useChainId, useGasPrice, useReadContract } from "wagmi";
import {
  DCA_CONFIG_PARAMS,
  ERC20_ABI,
  HBAR_WEIBAR_PER_TINYBAR,
  MEMEJOB_ABI,
  MEMEJOB_BUY_IN_TOKENS,
  MEMEJOB_SELL_IN_TOKENS,
  SCHEDULED_RUN_GAS,
  SCHEDULE_GAS_LIMIT,
  VAULT_ABI,
} from "~~/utils/scaffold-hbar/constants";
import { chainIdToHederaNetwork } from "~~/utils/scaffold-hbar/hederaAccountId";

/** On-chain polling for vault dashboard (balances, quotes, schedule). Much cheaper than refetch every block. */
const VAULT_ONCHAIN_POLL_MS = 15_000;

/** "stopped": the stored schedule already ran, was deleted or expired, so nothing will run until it is restarted. */
export type ScheduleState = "none" | "checking" | "pending" | "stopped";

export type DCAConfig = {
  memejob: Address;
  memeToken: Address;
  isBuy: boolean;
  amountPerRun: bigint;
  maxHbarIn: bigint;
};

export const useVaultData = (vaultAddress: Address | undefined) => {
  const balanceResult = useBalance({
    address: vaultAddress,
    query: { enabled: !!vaultAddress, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const strategyConfigResult = useReadContract({
    address: vaultAddress,
    abi: VAULT_ABI,
    functionName: "strategyConfig",
    query: { enabled: !!vaultAddress, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const intervalResult = useReadContract({
    address: vaultAddress,
    abi: VAULT_ABI,
    functionName: "intervalSeconds",
    query: { enabled: !!vaultAddress, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const nextScheduleResult = useReadContract({
    address: vaultAddress,
    abi: VAULT_ABI,
    functionName: "nextSchedule",
    query: { enabled: !!vaultAddress, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const ownerResult = useReadContract({
    address: vaultAddress,
    abi: VAULT_ABI,
    functionName: "owner",
    query: { enabled: !!vaultAddress, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const strategyResult = useReadContract({
    address: vaultAddress,
    abi: VAULT_ABI,
    functionName: "strategy",
    query: { enabled: !!vaultAddress, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const consecutiveFailuresResult = useReadContract({
    address: vaultAddress,
    abi: VAULT_ABI,
    functionName: "consecutiveFailures",
    query: { enabled: !!vaultAddress, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const dcaConfig = useMemo<DCAConfig | undefined>(() => {
    const rawBytes = strategyConfigResult.data as `0x${string}` | undefined;
    if (!rawBytes || rawBytes === "0x") return undefined;
    try {
      const decoded = decodeAbiParameters(DCA_CONFIG_PARAMS, rawBytes);
      const d = decoded[0] as {
        memejob: Address;
        memeToken: Address;
        isBuy: boolean;
        amountPerRun: bigint;
        maxHbarIn: bigint;
      };
      return {
        memejob: d.memejob,
        memeToken: d.memeToken,
        isBuy: d.isBuy,
        amountPerRun: d.amountPerRun,
        maxHbarIn: d.maxHbarIn,
      };
    } catch {
      return undefined;
    }
  }, [strategyConfigResult.data]);

  const hasConfig = !!dcaConfig && dcaConfig.memeToken !== zeroAddress;
  const intervalSeconds = intervalResult.data as bigint | undefined;

  const tokenBalanceResult = useReadContract({
    address: hasConfig ? dcaConfig!.memeToken : undefined,
    abi: ERC20_ABI,
    functionName: "balanceOf",
    args: vaultAddress ? [vaultAddress] : undefined,
    query: { enabled: !!vaultAddress && hasConfig, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const tokenSymbolResult = useReadContract({
    address: hasConfig ? dcaConfig!.memeToken : undefined,
    abi: ERC20_ABI,
    functionName: "symbol",
    query: { enabled: hasConfig },
  });

  const tokenDecimalsResult = useReadContract({
    address: hasConfig ? dcaConfig!.memeToken : undefined,
    abi: ERC20_ABI,
    functionName: "decimals",
    query: { enabled: hasConfig },
  });

  const buyCostResult = useReadContract({
    address: hasConfig ? dcaConfig!.memejob : undefined,
    abi: MEMEJOB_ABI,
    functionName: "getAmountOut",
    args: hasConfig ? [dcaConfig!.memeToken, dcaConfig!.amountPerRun, MEMEJOB_BUY_IN_TOKENS] : undefined,
    query: { enabled: hasConfig && dcaConfig!.isBuy, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const sellReturnResult = useReadContract({
    address: hasConfig ? dcaConfig!.memejob : undefined,
    abi: MEMEJOB_ABI,
    functionName: "getAmountOut",
    args: hasConfig ? [dcaConfig!.memeToken, dcaConfig!.amountPerRun, MEMEJOB_SELL_IN_TOKENS] : undefined,
    query: { enabled: hasConfig && !dcaConfig!.isBuy, refetchInterval: VAULT_ONCHAIN_POLL_MS },
  });

  const nextSchedule = nextScheduleResult.data as Address | undefined;
  const hasSchedule = !!nextSchedule && nextSchedule !== zeroAddress;
  const network = chainIdToHederaNetwork(useChainId());

  // `nextSchedule` alone cannot say whether the loop is alive: a run the vault could not pay for leaves it set.
  const scheduleResult = useQuery({
    queryKey: ["schedulePending", nextSchedule, network],
    queryFn: async () => {
      const res = await fetch(`/api/hedera/schedule?${new URLSearchParams({ address: nextSchedule!, network })}`);
      const body = (await res.json()) as { pending?: boolean; error?: string };
      if (!res.ok || body.pending === undefined) throw new Error(body.error ?? "Schedule lookup failed");
      return body.pending;
    },
    enabled: hasSchedule,
    refetchInterval: VAULT_ONCHAIN_POLL_MS,
  });

  const gasPriceResult = useGasPrice({ query: { refetchInterval: VAULT_ONCHAIN_POLL_MS } });
  const buyCost = buyCostResult.data as bigint | undefined;
  // Weibar, like the balance: the run's gas at today's price, plus what a buy spends.
  const buyWeibar = hasConfig && dcaConfig!.isBuy ? (buyCost ?? 0n) * HBAR_WEIBAR_PER_TINYBAR : 0n;
  const gasPrice = hasConfig ? gasPriceResult.data : undefined;
  const runCost = gasPrice !== undefined ? gasPrice * SCHEDULED_RUN_GAS + buyWeibar : undefined;
  // A run only starts while the vault covers its whole gas limit, so the last run leaves that much minus its cost behind.
  const runReserve = gasPrice !== undefined ? gasPrice * SCHEDULE_GAS_LIMIT + buyWeibar : undefined;
  const balance = balanceResult.data?.value;
  const runsFunded =
    runCost && runReserve !== undefined && balance !== undefined
      ? balance < runReserve
        ? 0n
        : (balance - runReserve) / runCost + 1n
      : undefined;

  return {
    hbarBalance: balanceResult.data,
    dcaConfig,
    hasConfig,
    intervalSeconds,
    nextSchedule,
    scheduleState: (!hasSchedule
      ? "none"
      : scheduleResult.data === undefined
        ? "checking"
        : scheduleResult.data
          ? "pending"
          : "stopped") as ScheduleState,
    runCost,
    runsFunded,
    owner: ownerResult.data as Address | undefined,
    strategy: strategyResult.data as Address | undefined,
    consecutiveFailures: consecutiveFailuresResult.data as bigint | undefined,
    tokenBalance: tokenBalanceResult.data as bigint | undefined,
    tokenSymbol: tokenSymbolResult.data as string | undefined,
    tokenDecimals: tokenDecimalsResult.data as number | undefined,
    buyCost,
    sellReturn: sellReturnResult.data as bigint | undefined,
    isLoading: strategyConfigResult.isLoading || ownerResult.isLoading,
  };
};
