# RentLock — Smart Rent Agreements on Stacks

RentLock is a pair of Clarity smart contracts that help landlords and tenants form simple, on-chain rental agreements with escrowed security deposits and on-chain rent payments.

Goals:
- Trust-minimized security deposit handling (escrow held by contract)
- Transparent rent payments with late-fee rules
- Simple termination and refund flows
- Optional independent dispute logging (no cross-contract calls)

Key constraints and design choices:
- No cross-contract calls or trait usage (per requirements)
- Two independent .clar contracts: `rental-agreement` and `dispute-resolution`
- Clean, minimal, and auditable logic
- Uses only necessary features to achieve core functionality

Directory layout
- Clarinet.toml — project configuration
- package.json — test and dev tooling metadata
- contracts/
  - rental-agreement.clar — main escrow + rent logic
  - dispute-resolution.clar — independent dispute registry

Contract: rental-agreement
- Parties: landlord (deployer by default) and tenant (set at agreement creation)
- Lifecycle:
  1) Landlord creates an agreement with parameters: monthly rent, deposit amount, start and end blocks, late fee bps, grace period.
  2) Tenant funds the security deposit.
  3) Tenant pays rent per period; contract records payments and late fees if applicable.
  4) Agreement may be terminated by landlord or tenant; deposit is released based on simple rules.
- Data stored per agreement ID (uint):
  - landlord, tenant principals
  - amounts (u128)
  - timing (block heights)
  - status flags
  - accounting of amounts paid and claimed
- Invariant: only the tenant may pay rent or fund deposit; only landlord may withdraw rent receipts; either party can terminate with defined outcomes.

Contract: dispute-resolution
- Independent log of disputes by agreementId
- Anyone can file a dispute with a small stake to reduce spam
- Dispute can be resolved by the filer or moderator (contract deployer) to close it
- No cross-contract interaction; agreementId is purely an external reference number

How to run
1) Install Clarinet if you haven’t: https://docs.hiro.so/clarinet
2) From project root, run:
   - `clarinet check` — validate syntax and type checks
   - `clarinet console` — optional interactive dev console

Notes
- Monetary values are represented as uints (micro-STX convention recommended by client code). This project does not enforce token decimals; the UI/wallet should format values.
- This sample is a starting point and not production audited.
