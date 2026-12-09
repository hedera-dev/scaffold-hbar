import { ethers } from "ethers";

const HERMES_LATEST_PRICE_URL =
  "https://hermes.pyth.network/v2/updates/price/latest";
const HEX_PREFIX = "0x";

function normalizePriceId(priceId) {
  return priceId.startsWith(HEX_PREFIX)
    ? priceId.slice(HEX_PREFIX.length)
    : priceId;
}

async function main() {
  const priceIds = process.argv.slice(2);

  if (priceIds.length === 0) {
    throw new Error(
      "Usage: node scripts-js/fetchPythUpdateData.js <price-id> [price-id...]"
    );
  }

  const url = new URL(HERMES_LATEST_PRICE_URL);

  for (const priceId of priceIds) {
    url.searchParams.append("ids[]", normalizePriceId(priceId));
  }

  // Hermes needs a Pyth API key since the Pyth Core upgrade of 2026-08-26.
  const apiKey = process.env.PYTH_API_KEY;
  if (!apiKey) {
    throw new Error(
      "PYTH_API_KEY is not set. Hermes needs a Pyth API key: https://docs.pyth.network/pro/pyth-core-upgrade"
    );
  }

  const response = await fetch(url, {
    headers: { Authorization: `Bearer ${apiKey}` },
  });

  if (!response.ok) {
    throw new Error(
      `Hermes request failed: ${response.status} ${response.statusText}`
    );
  }

  const payload = await response.json();
  const updateData = payload?.binary?.data;

  if (!Array.isArray(updateData) || updateData.length === 0) {
    throw new Error("Hermes response did not include binary update data");
  }

  const encoded = ethers.utils.defaultAbiCoder.encode(
    ["bytes[]"],
    [updateData.map((data) => `${HEX_PREFIX}${data}`)]
  );

  process.stdout.write(encoded);
}

main().catch((error) => {
  console.error(error.message);
  process.exit(1);
});
