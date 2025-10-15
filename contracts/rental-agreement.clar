;; RentLock Rental Agreement Contract
;; Handles security deposits, rent payments, and agreement lifecycle

;; Constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_PARAMS (err u101))
(define-constant ERR_AGREEMENT_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_INVALID_STATE (err u104))
(define-constant ERR_INSUFFICIENT_FUNDS (err u105))
(define-constant ERR_PAYMENT_FAILED (err u106))
(define-constant ERR_ALREADY_TERMINATED (err u107))

;; Agreement statuses
(define-constant STATUS_CREATED u0)
(define-constant STATUS_DEPOSIT_PAID u1)
(define-constant STATUS_ACTIVE u2)
(define-constant STATUS_TERMINATED u3)

;; Data Variables
(define-data-var next-agreement-id uint u1)
(define-data-var contract-deployer principal tx-sender)

;; Agreement structure
(define-map agreements
  { agreement-id: uint }
  {
    landlord: principal,
    tenant: principal,
    monthly-rent: uint,
    deposit-amount: uint,
    start-block: uint,
    end-block: uint,
    late-fee-bps: uint,
    grace-period-blocks: uint,
    status: uint,
    deposit-paid: uint,
    total-rent-collected: uint,
    last-payment-block: uint,
    termination-block: (optional uint)
  }
)

;; Payment tracking
(define-map rent-payments
  { agreement-id: uint, payment-number: uint }
  {
    amount-paid: uint,
    block-paid: uint,
    late-fee: uint,
    is-late: bool
  }
)

;; Rent collection tracking per agreement
(define-map rent-collection-counter
  { agreement-id: uint }
  { payment-count: uint }
)

;; Read-only functions
(define-read-only (get-agreement (agreement-id uint))
  (map-get? agreements { agreement-id: agreement-id })
)

(define-read-only (get-rent-payment (agreement-id uint) (payment-number uint))
  (map-get? rent-payments { agreement-id: agreement-id, payment-number: payment-number })
)

(define-read-only (get-next-agreement-id)
  (var-get next-agreement-id)
)

(define-read-only (calculate-blocks-per-month)
  ;; Approximately 4320 blocks per month (assuming 10-minute blocks)
  u4320
)

(define-read-only (calculate-late-fee (rent-amount uint) (late-fee-bps uint))
  ;; Calculate late fee based on basis points (1 bps = 0.01%)
  (/ (* rent-amount late-fee-bps) u10000)
)

(define-read-only (is-payment-late (agreement-id uint) (current-block uint))
  (match (map-get? agreements { agreement-id: agreement-id })
    agreement-data
    (let
      (
        (blocks-per-month (calculate-blocks-per-month))
        (expected-payment-block (+ (get start-block agreement-data) blocks-per-month))
        (grace-period (get grace-period-blocks agreement-data))
      )
      (> current-block (+ expected-payment-block grace-period))
    )
    false
  )
)

;; Public functions

;; Create a new rental agreement
(define-public (create-agreement 
    (tenant principal)
    (monthly-rent uint)
    (deposit-amount uint)
    (start-block uint)
    (end-block uint)
    (late-fee-bps uint)
    (grace-period-blocks uint)
  )
  (let
    (
      (agreement-id (var-get next-agreement-id))
    )
    ;; Validate inputs
    (asserts! (> monthly-rent u0) ERR_INVALID_PARAMS)
    (asserts! (> deposit-amount u0) ERR_INVALID_PARAMS)
    (asserts! (> end-block start-block) ERR_INVALID_PARAMS)
    (asserts! (<= late-fee-bps u1000) ERR_INVALID_PARAMS) ;; Max 10% late fee
    (asserts! (not (is-eq tenant tx-sender)) ERR_INVALID_PARAMS)
    
    ;; Create the agreement
    (map-set agreements
      { agreement-id: agreement-id }
      {
        landlord: tx-sender,
        tenant: tenant,
        monthly-rent: monthly-rent,
        deposit-amount: deposit-amount,
        start-block: start-block,
        end-block: end-block,
        late-fee-bps: late-fee-bps,
        grace-period-blocks: grace-period-blocks,
        status: STATUS_CREATED,
        deposit-paid: u0,
        total-rent-collected: u0,
        last-payment-block: u0,
        termination-block: none
      }
    )
    
    ;; Initialize rent collection counter
    (map-set rent-collection-counter
      { agreement-id: agreement-id }
      { payment-count: u0 }
    )
    
    ;; Increment next ID
    (var-set next-agreement-id (+ agreement-id u1))
    
    (ok agreement-id)
  )
)

;; Tenant pays security deposit
(define-public (pay-deposit (agreement-id uint) (amount uint))
  (match (map-get? agreements { agreement-id: agreement-id })
    agreement-data
    (begin
      ;; Verify caller is tenant and agreement is in correct state
      (asserts! (is-eq tx-sender (get tenant agreement-data)) ERR_UNAUTHORIZED)
      (asserts! (is-eq (get status agreement-data) STATUS_CREATED) ERR_INVALID_STATE)
      (asserts! (is-eq amount (get deposit-amount agreement-data)) ERR_INVALID_PARAMS)
      
      ;; Transfer STX to contract
      (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
      
      ;; Update agreement status
      (map-set agreements
        { agreement-id: agreement-id }
        (merge agreement-data {
          status: STATUS_DEPOSIT_PAID,
          deposit-paid: amount
        })
      )
      
      (ok true)
    )
    ERR_AGREEMENT_NOT_FOUND
  )
)

;; Tenant pays monthly rent
(define-public (pay-rent (agreement-id uint))
  (match (map-get? agreements { agreement-id: agreement-id })
    agreement-data
    (let
      (
        (current-block stacks-block-height)
        (is-late (is-payment-late agreement-id current-block))
        (base-rent (get monthly-rent agreement-data))
        (late-fee (if is-late 
                    (calculate-late-fee base-rent (get late-fee-bps agreement-data))
                    u0))
        (total-amount (+ base-rent late-fee))
        (payment-counter-data (default-to { payment-count: u0 } 
                                (map-get? rent-collection-counter { agreement-id: agreement-id })))
        (next-payment-number (+ (get payment-count payment-counter-data) u1))
      )
      ;; Verify caller is tenant and agreement is active
      (asserts! (is-eq tx-sender (get tenant agreement-data)) ERR_UNAUTHORIZED)
      (asserts! (>= (get status agreement-data) STATUS_DEPOSIT_PAID) ERR_INVALID_STATE)
      (asserts! (< (get status agreement-data) STATUS_TERMINATED) ERR_INVALID_STATE)
      (asserts! (>= current-block (get start-block agreement-data)) ERR_INVALID_STATE)
      (asserts! (<= current-block (get end-block agreement-data)) ERR_INVALID_STATE)
      
      ;; Transfer STX to contract
      (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
      
      ;; Record payment
      (map-set rent-payments
        { agreement-id: agreement-id, payment-number: next-payment-number }
        {
          amount-paid: total-amount,
          block-paid: current-block,
          late-fee: late-fee,
          is-late: is-late
        }
      )
      
      ;; Update agreement status and counters
      (map-set agreements
        { agreement-id: agreement-id }
        (merge agreement-data {
          status: STATUS_ACTIVE,
          total-rent-collected: (+ (get total-rent-collected agreement-data) total-amount),
          last-payment-block: current-block
        })
      )
      
      ;; Update payment counter
      (map-set rent-collection-counter
        { agreement-id: agreement-id }
        { payment-count: next-payment-number }
      )
      
      (ok { payment-number: next-payment-number, total-paid: total-amount, late-fee: late-fee })
    )
    ERR_AGREEMENT_NOT_FOUND
  )
)

;; Landlord withdraws collected rent
(define-public (withdraw-rent (agreement-id uint) (amount uint))
  (match (map-get? agreements { agreement-id: agreement-id })
    agreement-data
    (begin
      ;; Verify caller is landlord
      (asserts! (is-eq tx-sender (get landlord agreement-data)) ERR_UNAUTHORIZED)
      (asserts! (<= amount (get total-rent-collected agreement-data)) ERR_INSUFFICIENT_FUNDS)
      
      ;; Transfer STX from contract to landlord
      (try! (as-contract (stx-transfer? amount tx-sender (get landlord agreement-data))))
      
      ;; Update collected amount
      (map-set agreements
        { agreement-id: agreement-id }
        (merge agreement-data {
          total-rent-collected: (- (get total-rent-collected agreement-data) amount)
        })
      )
      
      (ok amount)
    )
    ERR_AGREEMENT_NOT_FOUND
  )
)

;; Terminate agreement (can be called by either party)
(define-public (terminate-agreement (agreement-id uint) (reason (string-ascii 128)))
  (match (map-get? agreements { agreement-id: agreement-id })
    agreement-data
    (let
      (
        (current-block stacks-block-height)
        (is-landlord (is-eq tx-sender (get landlord agreement-data)))
        (is-tenant (is-eq tx-sender (get tenant agreement-data)))
      )
      ;; Verify caller is either landlord or tenant
      (asserts! (or is-landlord is-tenant) ERR_UNAUTHORIZED)
      (asserts! (< (get status agreement-data) STATUS_TERMINATED) ERR_ALREADY_TERMINATED)
      
      ;; Mark agreement as terminated
      (map-set agreements
        { agreement-id: agreement-id }
        (merge agreement-data {
          status: STATUS_TERMINATED,
          termination-block: (some current-block)
        })
      )
      
      (ok { terminated-by: tx-sender, reason: reason, block: current-block })
    )
    ERR_AGREEMENT_NOT_FOUND
  )
)

;; Refund deposit (called after termination)
(define-public (refund-deposit (agreement-id uint) (refund-amount uint))
  (match (map-get? agreements { agreement-id: agreement-id })
    agreement-data
    (begin
      ;; Only landlord can initiate refund
      (asserts! (is-eq tx-sender (get landlord agreement-data)) ERR_UNAUTHORIZED)
      (asserts! (is-eq (get status agreement-data) STATUS_TERMINATED) ERR_INVALID_STATE)
      (asserts! (<= refund-amount (get deposit-paid agreement-data)) ERR_INVALID_PARAMS)
      
      ;; Transfer refund to tenant
      (if (> refund-amount u0)
        (try! (as-contract (stx-transfer? refund-amount tx-sender (get tenant agreement-data))))
        true
      )
      
      ;; Landlord keeps the remaining deposit (for damages, etc.)
      (let
        (
          (remaining-deposit (- (get deposit-paid agreement-data) refund-amount))
        )
        (if (> remaining-deposit u0)
          (try! (as-contract (stx-transfer? remaining-deposit tx-sender (get landlord agreement-data))))
          true
        )
      )
      
      ;; Update deposit paid to 0
      (map-set agreements
        { agreement-id: agreement-id }
        (merge agreement-data { deposit-paid: u0 })
      )
      
      (ok { refunded-to-tenant: refund-amount, kept-by-landlord: (- (get deposit-paid agreement-data) refund-amount) })
    )
    ERR_AGREEMENT_NOT_FOUND
  )
)

;; title: rental-agreement
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

