;; RentLock Dispute Resolution (Independent)
;; Simple registry to file and resolve disputes without cross-contract calls

(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_INVALID_PARAMS (err u201))
(define-constant ERR_NOT_FOUND (err u202))
(define-constant ERR_ALREADY_RESOLVED (err u203))

(define-data-var moderator principal tx-sender)
(define-data-var next-dispute-id uint u1)

(define-map disputes
  { dispute-id: uint }
  {
    filer: principal,
    agreement-id: uint,              ;; External reference only (no cross calls)
    title: (string-ascii 64),
    description: (string-ascii 256),
    staked: uint,
    opened-at: uint,
    resolved: bool,
    resolution-note: (optional (string-ascii 128)),
    resolved-at: (optional uint)
  }
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (get-next-dispute-id)
  (var-get next-dispute-id)
)

(define-public (file-dispute 
  (agreement-id uint)
  (title (string-ascii 64))
  (description (string-ascii 256))
  (stake uint)
)
  (let
    (
      (new-id (var-get next-dispute-id))
      (now stacks-block-height)
    )
    (asserts! (> stake u0) ERR_INVALID_PARAMS)
    (asserts! (> (len title) u0) ERR_INVALID_PARAMS)
    (asserts! (> (len description) u0) ERR_INVALID_PARAMS)

    ;; take stake into the contract to reduce spam
    (try! (stx-transfer? stake tx-sender (as-contract tx-sender)))

    (map-set disputes { dispute-id: new-id }
      {
        filer: tx-sender,
        agreement-id: agreement-id,
        title: title,
        description: description,
        staked: stake,
        opened-at: now,
        resolved: false,
        resolution-note: none,
        resolved-at: none
      }
    )

    (var-set next-dispute-id (+ new-id u1))
    (ok new-id)
  )
)

(define-public (resolve-dispute 
  (dispute-id uint)
  (note (string-ascii 128))
  (refund-stake bool)
)
  (match (map-get? disputes { dispute-id: dispute-id })
    d
    (let
      (
        (is-moderator (is-eq tx-sender (var-get moderator)))
        (is-filer (is-eq tx-sender (get filer d)))
        (now stacks-block-height)
      )
      ;; Only moderator or original filer can resolve
      (asserts! (or is-moderator is-filer) ERR_UNAUTHORIZED)
      (asserts! (not (get resolved d)) ERR_ALREADY_RESOLVED)

      ;; Optionally refund stake to filer
      (if (and refund-stake (> (get staked d) u0))
        (try! (as-contract (stx-transfer? (get staked d) tx-sender (get filer d))))
        true
      )

      (map-set disputes { dispute-id: dispute-id }
        (merge d {
          resolved: true,
          resolution-note: (some note),
          resolved-at: (some now)
        })
      )

      (ok { id: dispute-id, resolved: true })
    )
    ERR_NOT_FOUND
  )
)

;; title: dispute-resolution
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

