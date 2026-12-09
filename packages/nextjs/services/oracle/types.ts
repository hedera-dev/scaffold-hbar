export type OracleProviderId = "chainlink" | "supra";

export type OraclePair = {
  id: string;
  baseSymbol: string;
  quoteSymbol: string;
  baseDecimals: number;
  quoteDecimals: number;
  displayDecimals: number;
};

export type OracleProvider = {
  id: OracleProviderId;
  label: string;
  contractName: string;
  deployCommand: string;
  pairs: readonly OraclePair[];
  /** A price older than this is labelled stale: the provider's heartbeat plus a margin. */
  staleAfterSeconds: number;
};
