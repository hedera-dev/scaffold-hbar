import { NextResponse } from "next/server";

const MIRROR_BASE: Record<string, string> = {
  testnet: process.env.HEDERA_MIRROR_TESTNET_URL ?? "https://testnet.mirrornode.hedera.com",
  mainnet: process.env.HEDERA_MIRROR_MAINNET_URL ?? "https://mainnet.mirrornode.hedera.com",
};

const EVM_ADDRESS_RE = /^0x[0-9a-fA-F]{40}$/;

type MirrorSchedule = { deleted?: boolean; executed_timestamp?: string | null; expiration_time?: string | null };

/**
 * Whether a schedule is still waiting to run. A schedule the vault could not pay for still "executes" on Hedera (with
 * INSUFFICIENT_PAYER_BALANCE), so executed, deleted or expired all mean the vault's loop has stopped.
 */
export async function GET(req: Request) {
  const { searchParams } = new URL(req.url);
  const address = searchParams.get("address");
  const network = (searchParams.get("network") ?? "testnet").toLowerCase();

  if (!address || !EVM_ADDRESS_RE.test(address)) {
    return NextResponse.json({ error: "Missing or invalid schedule address" }, { status: 400 });
  }

  // Schedules are addressed by their long-zero EVM address, which is the entity number in hex.
  const scheduleId = `0.0.${BigInt(address)}`;
  const base = MIRROR_BASE[network] ?? MIRROR_BASE.testnet;

  try {
    const res = await fetch(`${base}/api/v1/schedules/${scheduleId}`, { cache: "no-store" });
    if (res.status === 404) return NextResponse.json({ pending: false });
    if (!res.ok) {
      return NextResponse.json({ error: "Mirror node request failed", status: res.status }, { status: 502 });
    }

    const schedule = (await res.json()) as MirrorSchedule;
    const expired = !!schedule.expiration_time && Number(schedule.expiration_time) * 1000 < Date.now();
    return NextResponse.json({ pending: !schedule.deleted && !schedule.executed_timestamp && !expired });
  } catch (e) {
    console.error("[api/hedera/schedule]", e);
    return NextResponse.json({ error: "Schedule lookup failed" }, { status: 502 });
  }
}
