# Cobox NFT — Architecture

This document describes the smart-contract architecture for the Cobox NFT layer, **deployed on BNB Smart Chain (BSC, Chain ID 56)**.

---

## 1. Contract Hierarchy

Both production NFTs share a single revenue/treasury base. All inheritance resolves to BNB-denominated treasury logic.

```mermaid
classDiagram
    class CoboxNFTRevenue {
        <<abstract>>
        +uint256 mintPrice
        +address treasury
        +uint256 pendingTreasuryWithdrawals
        +setMintPrice()
        +setTreasury()
        +pause() / unpause()
        +withdrawTreasury()
        +recoverUntrackedNative()
        #_collectMintPayment()
    }
    class AccessControl
    class Pausable
    class ReentrancyGuard
    class ERC721
    class ERC721URIStorage
    class ERC2981

    class UsernameNFT {
        symbol = CBXU
        +mintUsername()
        +mintUsernameFor() [SPONSOR]
        +reserveUsername()
        +burnUsername()
        one-per-wallet
    }
    class EnvironmentNFT {
        symbol = CBXE
        +mintEnvironment()
        +mintEnvironmentFor() [SPONSOR]
        +updateMetadata()
        +updateRoyalty()
        ERC-2981 royalties
    }

    AccessControl <|-- CoboxNFTRevenue
    Pausable <|-- CoboxNFTRevenue
    ReentrancyGuard <|-- CoboxNFTRevenue
    CoboxNFTRevenue <|-- UsernameNFT
    CoboxNFTRevenue <|-- EnvironmentNFT
    ERC721 <|-- UsernameNFT
    ERC721URIStorage <|-- UsernameNFT
    ERC721 <|-- EnvironmentNFT
    ERC721URIStorage <|-- EnvironmentNFT
    ERC2981 <|-- EnvironmentNFT
```

---

## 2. Username Mint Flow (user-paid, on BNB Smart Chain)

A user signs and pays `mintPrice` in **BNB**; the username NFT is minted to `msg.sender`. There is intentionally **no admin/third-party mint to arbitrary wallets** for usernames — this prevents griefing.

```mermaid
sequenceDiagram
    participant User as User Wallet
    participant UN as UsernameNFT (BSC)
    participant T as Treasury (BNB)

    User->>UN: mintUsername(username, metadataURI) + BNB
    UN->>UN: _collectMintPayment() (msg.value == mintPrice)
    UN->>UN: validate charset + length (3..32, a-z 0-9 _)
    UN->>UN: check !taken && !reserved && !banned
    UN->>UN: _safeMint(msg.sender, tokenId)
    UN-->>User: UsernameNFT (CBXU) minted
    Note over UN,T: BNB revenue accrues in pendingTreasuryWithdrawals
    User->>UN: withdrawTreasury() (permissionless)
    UN->>T: transfer BNB to on-chain treasury
```

---

## 3. Sponsored (gas-less) Onboarding Flow

For onboarding, a backend wallet holding `SPONSOR_ROLE` can mint on a user's behalf — but only if it was **pre-whitelisted**, and only up to an on-chain cap.

```mermaid
flowchart TD
    A[Backend Sponsor Wallet] -->|mintUsernameFor / mintEnvironmentFor| B{Has SPONSOR_ROLE?}
    B -->|No| X[Revert: AccessControl]
    B -->|Yes| C{sponsorWhitelisted?}
    C -->|No| Y[Cannot hold role:<br/>SponsorNotWhitelisted]
    C -->|Yes| D{sponsoredMintsUsed < limit?}
    D -->|No| Z[Revert: SponsoredMintLimitReached]
    D -->|Yes| E[Mint NFT to user wallet]
    E --> F[sponsoredMintsUsed += 1]
    F --> G[emit SponsoredMintUsed]
```

---

## 4. Treasury / Revenue Sweep (BNB)

```mermaid
flowchart LR
    M[Paid Mints<br/>BNB in] --> P[pendingTreasuryWithdrawals]
    P -->|withdrawTreasury<br/>permissionless| TR[treasury address<br/>BNB out]
    subgraph Controls
      FA[ADMIN_FINANCE_ROLE] -->|setTreasury| TR
      FA -->|setMintPrice| M
      FA -->|recoverUntrackedNative| TR
    end
    note1[Caller of withdrawTreasury<br/>cannot redirect funds]
```

Key property: anyone can *trigger* a sweep (a gas-paying sweeper bot), but funds always go to `treasury`, and only `ADMIN_FINANCE_ROLE` can change `treasury`.

---

## 5. Role Hierarchy

| Role | Holder (recommended) | Powers |
|------|----------------------|--------|
| `DEFAULT_ADMIN_ROLE` | Multisig (Gnosis Safe on BNB Chain) | Grant/revoke roles, ban usernames, manage sponsor whitelist |
| `ADMIN_FINANCE_ROLE` | Multisig | Set mint price, set treasury, set caps, recover native |
| `PAUSER_ROLE` | Multisig / ops | Emergency pause/unpause |
| `METADATA_ROLE` | Backend service | Update environment metadata/royalty |
| `SPONSOR_ROLE` | Whitelisted backend wallet | Gas-less onboarding mints (capped) |
| `RESERVATION_ROLE` | Backend service | Reserve/unreserve usernames |

---

## 6. Place in the Cobox Platform

```mermaid
flowchart TB
    subgraph OffChain[Off-chain — Cobox backend]
      FE[Frontend / Creator Portal]
      API[NFT Service / API]
      IDX[Indexer DB]
    end
    subgraph OnChain[On-chain — BNB Smart Chain, ID 56]
      UN[UsernameNFT CBXU]
      EN[EnvironmentNFT CBXE]
      TR[Treasury BNB]
    end

    FE --> API
    API -->|sponsored mint / reads| UN
    API -->|sponsored mint / reads| EN
    UN -->|events| IDX
    EN -->|events| IDX
    UN --> TR
    EN --> TR
```

The contracts in this repository are the **on-chain source of truth**. Off-chain services index emitted events (`UsernameMinted`, `EnvironmentMinted`, `TreasuryWithdrawn`, etc.) but cannot bypass on-chain enforcement such as one-username-per-wallet or the royalty cap.
