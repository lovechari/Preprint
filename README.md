# Preprint

A Stacks blockchain smart contract that establishes immutable priority timestamps for academic research papers before peer review. By anchoring a document's cryptographic hash to a specific block height at the moment of submission, Preprint creates an unforgeable chain-of-custody record that eliminates authorship and plagiarism disputes at the source.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Contract Architecture](#contract-architecture)
  - [Constants](#constants)
  - [Data Storage](#data-storage)
- [Contract Functions](#contract-functions)
  - [Public Functions](#public-functions)
  - [Read-Only Functions](#read-only-functions)
- [Error Reference](#error-reference)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Usage Examples](#usage-examples)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

Academic priority disputes — who published first, who plagiarized whom — are expensive, slow, and often inconclusive. Preprint solves this by recording a SHA-256 (or IPFS CID) hash of a paper on the Stacks blockchain the moment it is submitted. Because block timestamps are immutable and globally verifiable, any party can independently confirm who registered a given document hash first, without relying on a trusted third party.

Preprints can be revised (new versions), retracted, co-authored by multiple principals, and linked to a formal DOI after peer review. All historical states remain permanently readable on-chain.

---

## Features

- **Immutable priority proof** — the submission block height becomes the legally-meaningful timestamp for authorship priority
- **Duplicate detection** — the contract rejects any content hash already registered, preventing duplicate claims
- **Version history** — each revision of a preprint is snapshotted with its own hash, block height, and change summary
- **Co-authorship management** — submitters invite co-authors; invitees must explicitly confirm their association
- **Retraction support** — retracted preprints remain readable on-chain for historical integrity; only their active status changes
- **DOI linking** — once formally published, any author can attach an official DOI to the on-chain record
- **Per-submitter index** — each principal's full submission history is queryable by sequence number
- **Fee collection** — a 1 STX submission fee funds contract operations; the contract owner can withdraw accumulated fees
- **Priority verification** — a single read-only call returns the first registrant, block height, and status for any content hash

---

## Contract Architecture

### Constants

| Constant | Value | Description |
|---|---|---|
| `SUBMISSION-FEE` | `u1000000` | Fee per submission in micro-STX (1 STX) |
| `MAX-TITLE-LEN` | `u256` | Maximum title length in bytes |
| `MAX-ABSTRACT-LEN` | `u1024` | Maximum abstract length in bytes |
| `MAX-AUTHORS-LEN` | `u512` | Maximum authors field length in bytes |
| `MAX-KEYWORDS-LEN` | `u256` | Maximum keywords field length in bytes |
| `MAX-DOI-LEN` | `u128` | Maximum DOI string length in bytes |
| `MAX-COAUTHORS` | `u10` | Maximum co-authors per preprint |

### Data Storage

**Maps**

| Map | Key | Value | Purpose |
|---|---|---|---|
| `preprints` | `preprint-id` | Full preprint record | Core storage for all preprint metadata and state |
| `hash-to-id` | `content-hash` | `preprint-id` | Reverse index; enables priority lookups by document hash |
| `submitter-count` | `submitter` | `count` | Tracks how many preprints each principal has submitted |
| `submitter-preprints` | `submitter, seq` | `preprint-id` | Ordered list of preprints per submitter |
| `coauthors` | `preprint-id, coauthor` | `confirmed, added-at` | Co-author registry with confirmation status |
| `coauthor-count` | `preprint-id` | `count` | Number of co-authors per preprint |
| `version-history` | `preprint-id, version` | Hash, timestamp, summary | Full snapshot of every version of a preprint |

**Data Variables**

| Variable | Type | Description |
|---|---|---|
| `next-preprint-id` | `uint` | Auto-incrementing ID assigned to each new submission |
| `total-preprints` | `uint` | Count of active (non-retracted) preprints |
| `treasury-balance` | `uint` | Accumulated submission fees held by the contract |

---

## Contract Functions

### Public Functions

---

#### `submit-preprint`

Registers a new preprint on-chain. The caller's Stacks address becomes the submitter of record. A submission fee of 1 STX is collected. The content hash is indexed immediately, establishing the priority timestamp at the current block height.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `content-hash` | `(buff 64)` | SHA-256 hash or IPFS CID of the paper document, encoded as a 64-byte buffer |
| `title` | `(string-ascii 256)` | Human-readable paper title (1 to 256 characters) |
| `abstract` | `(string-ascii 1024)` | Paper abstract (1 to 1024 characters) |
| `authors` | `(string-ascii 512)` | Comma-separated list of author names (1 to 512 characters) |
| `keywords` | `(string-ascii 256)` | Comma-separated keywords (0 to 256 characters) |

**Returns** `(ok uint)` — the newly assigned preprint ID on success.

**Errors** `ERR-INVALID-HASH`, `ERR-INVALID-TITLE`, `ERR-INVALID-ABSTRACT`, `ERR-INVALID-AUTHORS`, `ERR-ALREADY-REGISTERED`, `ERR-INVALID-FEE`, `ERR-TRANSFER-FAILED`

---

#### `revise-preprint`

Submits a new version of an existing preprint. The previous content hash index is removed and replaced with the new hash. The version counter is incremented and a snapshot of the new version is stored in `version-history`. Only the submitter or a confirmed co-author may call this function.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `preprint-id` | `uint` | ID of the preprint to revise |
| `new-content-hash` | `(buff 64)` | 64-byte hash of the revised document |
| `change-summary` | `(string-ascii 256)` | Short description of what changed in this revision |

**Returns** `(ok uint)` — the new version number on success.

**Errors** `ERR-NOT-FOUND`, `ERR-NOT-AUTHOR`, `ERR-ALREADY-RETRACTED`, `ERR-INVALID-HASH`, `ERR-SAME-HASH`, `ERR-ALREADY-REGISTERED`

---

#### `retract-preprint`

Marks a preprint as retracted. Only the original submitter (not co-authors) may retract. The preprint record remains permanently readable on-chain; the `is-retracted` flag is set to `true` and the reason is stored. The active preprint counter is decremented.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `preprint-id` | `uint` | ID of the preprint to retract |
| `reason` | `(string-ascii 256)` | Non-empty explanation for the retraction |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-ALREADY-RETRACTED`, `ERR-INVALID-TITLE`

---

#### `add-coauthor`

Submitter invites a principal as a co-author. The invited party is recorded immediately but their `confirmed` flag is set to `false` until they call `confirm-coauthorship`. A maximum of 10 co-authors may be added per preprint.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `preprint-id` | `uint` | ID of the preprint |
| `coauthor` | `principal` | Stacks address of the co-author to invite |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-ALREADY-RETRACTED`, `ERR-INVALID-COAUTHOR`, `ERR-MAX-COAUTHORS`, `ERR-COAUTHOR-EXISTS`

---

#### `confirm-coauthorship`

Called by an invited co-author to confirm their association with a preprint. Once confirmed, the co-author gains the ability to revise the preprint and set its DOI. A principal may only confirm once; subsequent calls are rejected.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `preprint-id` | `uint` | ID of the preprint for which to confirm authorship |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-FOUND`, `ERR-ALREADY-RETRACTED`, `ERR-COAUTHOR-EXISTS`

---

#### `set-doi`

Attaches a Digital Object Identifier to a preprint once the paper has been formally published and assigned a DOI by a journal or conference. Callable by the submitter or any confirmed co-author.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `preprint-id` | `uint` | ID of the preprint |
| `doi` | `(string-ascii 128)` | The DOI string (e.g., `10.1000/xyz123`) |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-FOUND`, `ERR-NOT-AUTHOR`, `ERR-ALREADY-RETRACTED`, `ERR-INVALID-TITLE`

---

#### `withdraw-fees`

Allows the contract owner to withdraw a specified amount of accumulated submission fees from the contract treasury. Only the address that deployed the contract may call this function.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `amount` | `uint` | Amount in micro-STX to withdraw |

**Returns** `(ok uint)` — the amount withdrawn on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-INVALID-FEE`

---

### Read-Only Functions

---

#### `get-preprint`

Returns the full preprint record for a given ID, or `none` if the ID does not exist.

**Parameters:** `preprint-id (uint)`

**Returns:** `(optional { submitter, content-hash, title, abstract, authors, keywords, doi, submitted-at, last-updated-at, version, is-retracted, retraction-reason })`

---

#### `get-id-by-hash`

Looks up the preprint ID associated with a content hash. This is the primary on-chain lookup for determining whether a document has already been registered.

**Parameters:** `content-hash (buff 64)`

**Returns:** `(optional { preprint-id: uint })`

---

#### `verify-priority`

The primary anti-plagiarism query. Given a content hash, returns a summary of who registered it first and when. Returns `none` if the hash has never been registered.

**Parameters:** `content-hash (buff 64)`

**Returns:** `(optional { preprint-id, submitter, submitted-at, title, version, is-retracted })`

---

#### `get-version-snapshot`

Returns the stored snapshot for a specific version of a preprint, including the content hash, block height, and change summary at that version.

**Parameters:** `preprint-id (uint)`, `version (uint)`

**Returns:** `(optional { content-hash, updated-at, change-summary })`

---

#### `get-coauthor-entry`

Returns the co-author record for a given principal on a given preprint, including whether they have confirmed their authorship and the block height at which they were added.

**Parameters:** `preprint-id (uint)`, `coauthor (principal)`

**Returns:** `(optional { confirmed: bool, added-at: uint })`

---

#### `get-coauthor-count-for`

Returns the number of co-authors currently registered on a preprint.

**Parameters:** `preprint-id (uint)`

**Returns:** `uint`

---

#### `get-submission-count`

Returns the total number of preprints ever submitted by a given principal.

**Parameters:** `submitter (principal)`

**Returns:** `uint`

---

#### `get-submission-at`

Returns the preprint ID at a given sequence index in a submitter's history. Indexes are zero-based and ordered by submission time.

**Parameters:** `submitter (principal)`, `seq (uint)`

**Returns:** `(optional { preprint-id: uint })`

---

#### `get-total-preprints`

Returns the current count of active (non-retracted) preprints on the platform.

**Returns:** `uint`

---

#### `get-next-preprint-id`

Returns the ID that will be assigned to the next submitted preprint.

**Returns:** `uint`

---

#### `get-treasury-balance`

Returns the current amount of micro-STX held in the contract treasury from accumulated submission fees.

**Returns:** `uint`

---

#### `get-submission-fee`

Returns the fixed submission fee in micro-STX.

**Returns:** `uint` (always `1000000`)

---

## Error Reference

| Code | Constant | Triggered When |
|---|---|---|
| `u100` | `ERR-NOT-AUTHORIZED` | Caller lacks permission for the operation (e.g., non-owner withdrawal, non-submitter retraction) |
| `u101` | `ERR-ALREADY-REGISTERED` | Content hash is already indexed on-chain |
| `u102` | `ERR-NOT-FOUND` | Preprint ID or co-author entry does not exist |
| `u103` | `ERR-INVALID-HASH` | Content hash is not exactly 64 bytes |
| `u104` | `ERR-INVALID-TITLE` | Title is empty, exceeds limit, or DOI validation failed |
| `u105` | `ERR-INVALID-ABSTRACT` | Abstract is empty or exceeds 1024 characters |
| `u106` | `ERR-INVALID-AUTHORS` | Authors field is empty or exceeds 512 characters |
| `u107` | `ERR-ALREADY-RETRACTED` | Operation attempted on a retracted preprint |
| `u108` | `ERR-NOT-AUTHOR` | Caller is neither the submitter nor a confirmed co-author |
| `u109` | `ERR-INVALID-VERSION` | Reserved for version validation errors |
| `u110` | `ERR-SAME-HASH` | Revision content hash is identical to the current version |
| `u111` | `ERR-INVALID-FEE` | Fee amount is zero, exceeds balance, or caller has insufficient STX |
| `u112` | `ERR-TRANSFER-FAILED` | STX transfer failed during submission |
| `u113` | `ERR-INVALID-COAUTHOR` | Submitter attempted to add themselves as a co-author |
| `u114` | `ERR-COAUTHOR-EXISTS` | Co-author is already registered or has already confirmed |
| `u115` | `ERR-MAX-COAUTHORS` | Preprint already has the maximum of 10 co-authors |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for test runner)
- [Git](https://git-scm.com/)

### Install Clarinet

```bash
# macOS via Homebrew
brew install clarinet

# Or via cargo
cargo install clarinet
```

Verify the installation:

```bash
clarinet --version
```

### Clone and Initialize the Project

```bash
git clone https://github.com/your-org/preprint.git
cd preprint
clarinet check
```

`clarinet check` parses and type-checks all Clarity contracts. A clean run with no errors confirms the project is correctly configured.

---

## Testing

Run the full test suite using Clarinet's integrated test runner:

```bash
clarinet test
```

Run a specific test file:

```bash
clarinet test tests/preprint_test.ts
```

Launch an interactive REPL session to call contract functions manually against a local simulated chain:

```bash
clarinet console
```

Example REPL session:

```clarity
;; Submit a preprint from the default wallet
(contract-call? .preprint submit-preprint
  0x0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f40
  "On the Efficiency of Distributed Consensus Mechanisms"
  "We present a novel proof-of-history construction..."
  "Alice Smith, Bob Jones"
  "blockchain, consensus, distributed systems"
)

;; Verify priority for that hash
(contract-call? .preprint verify-priority
  0x0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f40
)
```

---

## Deployment

### Local Deployment (Devnet)

Start a local Stacks devnet:

```bash
clarinet integrate
```

This spins up a local Bitcoin node, Stacks node, and the Hiro Explorer UI. Contracts defined in `Clarinet.toml` are automatically deployed to the devnet on startup.

### Testnet Deployment

1. Ensure you have a funded Stacks testnet wallet. You can request testnet STX from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Set your mnemonic as an environment variable:

```bash
export STACKS_MNEMONIC="your twenty-four word mnemonic phrase here"
```

3. Deploy using the Stacks CLI:

```bash
npx @stacks/cli deploy-contract \
  --contract-name preprint \
  --contract-file contracts/preprint.clar \
  --network testnet \
  --fee 2000
```

4. Confirm the transaction in the [Hiro Explorer (testnet)](https://explorer.hiro.so/?chain=testnet).

### Mainnet Deployment

Replace `--network testnet` with `--network mainnet` and ensure the deploying wallet holds sufficient STX for the transaction fee. Verify contract behavior exhaustively on testnet before deploying to mainnet.

```bash
npx @stacks/cli deploy-contract \
  --contract-name preprint \
  --contract-file contracts/preprint.clar \
  --network mainnet \
  --fee 5000
```

The address that signs the deployment transaction becomes `CONTRACT-OWNER` and is the only principal authorized to call `withdraw-fees`.

---

## Usage Examples

### Submitting a Preprint

Compute the SHA-256 of your document and encode it as a 64-byte hex buffer, then call `submit-preprint` with 1 STX attached:

```typescript
import { makeContractCall, bufferCV, stringAsciiCV } from "@stacks/transactions";

const txOptions = {
  contractAddress: "SP...",
  contractName: "preprint",
  functionName: "submit-preprint",
  functionArgs: [
    bufferCV(Buffer.from(sha256HashHex, "hex")),
    stringAsciiCV("Title of the Paper"),
    stringAsciiCV("Abstract text..."),
    stringAsciiCV("Author One, Author Two"),
    stringAsciiCV("keyword1, keyword2"),
  ],
  // ...
};
```

### Verifying Priority

Anyone can verify the first registrant of a document hash without a transaction:

```typescript
import { callReadOnlyFunction, bufferCV } from "@stacks/transactions";

const result = await callReadOnlyFunction({
  contractAddress: "SP...",
  contractName: "preprint",
  functionName: "verify-priority",
  functionArgs: [bufferCV(Buffer.from(sha256HashHex, "hex"))],
  network: new StacksMainnet(),
  senderAddress: "SP...",
});
```

The response includes the submitter's address, the block height of first registration, the title, version, and retraction status.

---

## Security Considerations

- **Content hash integrity** — the contract stores and indexes hashes; it does not validate that the off-chain document matching the hash actually exists. Authors must ensure they retain and publish the document corresponding to the registered hash.
- **Hash function choice** — the contract accepts any 64-byte buffer. SHA-256 produces a 32-byte digest; encode it as a 64-character lowercase hex string and convert to a `buff 64` when calling the contract. IPFS CIDs may be used directly if they fit within 64 bytes.
- **Retraction finality** — retracted records are never deleted. Any claim of non-existence for a retracted preprint is contradicted by direct chain queries.
- **Co-author confirmation** — an unconfirmed co-author has no write privileges. Always confirm co-authorship before expecting revision access.
- **Owner key security** — the `CONTRACT-OWNER` constant is fixed at deployment to `tx-sender`. If the deploying key is compromised, treasury funds are at risk. Use a multisig or hardware wallet for deployment.
- **Fee parameter** — `SUBMISSION-FEE` is a compile-time constant. Changes require redeployment of a new contract version.

---

## License

MIT License. See [LICENSE](LICENSE) for full text.