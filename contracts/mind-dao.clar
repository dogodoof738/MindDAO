;; MindDAO - Mental Health DAO Smart Contract
;; A community-driven wellness support fund enabling members to contribute,
;; propose initiatives, vote on funding, and distribute support

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-MEMBER (err u101))
(define-constant ERR-NOT-MEMBER (err u102))
(define-constant ERR-INSUFFICIENT-FUNDS (err u103))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u104))
(define-constant ERR-VOTING-ENDED (err u105))
(define-constant ERR-ALREADY-VOTED (err u106))
(define-constant ERR-PROPOSAL-NOT-APPROVED (err u107))
(define-constant ERR-SUPPORT-REQUEST-NOT-FOUND (err u108))
(define-constant ERR-ALREADY-APPROVED (err u109))
(define-constant ERR-INVALID-AMOUNT (err u110))
(define-constant ERR-PROPOSAL-EXPIRED (err u111))

;; Minimum contribution amount (0.1 STX)
(define-constant MIN-CONTRIBUTION u100000)
;; Minimum proposal amount (0.5 STX)
(define-constant MIN-PROPOSAL-AMOUNT u500000)
;; Maximum support request amount (10 STX)
(define-constant MAX-SUPPORT-AMOUNT u10000000)
;; Proposal voting duration (144 blocks = ~24 hours)
(define-constant VOTING-DURATION u144)
;; Minimum votes required for proposal approval
(define-constant MIN-VOTES-REQUIRED u3)

;; Data structures
(define-map members
  principal
  {
    username: (string-ascii 50),
    bio: (string-ascii 200),
    reputation-score: uint,
    total-contributed: uint,
    join-block: uint,
    active: bool
  }
)

(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    amount-requested: uint,
    votes-for: uint,
    votes-against: uint,
    created-at: uint,
    voting-ends: uint,
    executed: bool,
    approved: bool
  }
)

(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, block-height: uint }
)

(define-map support-requests
  uint
  {
    requester: principal,
    reason: (string-ascii 300),
    amount-requested: uint,
    approvals: uint,
    created-at: uint,
    distributed: bool,
    urgent: bool
  }
)

(define-map support-approvals
  { request-id: uint, approver: principal }
  { approved: bool, block-height: uint }
)

;; Data variables
(define-data-var total-members uint u0)
(define-data-var total-proposals uint u0)
(define-data-var total-support-requests uint u0)
(define-data-var total-fund-balance uint u0)
(define-data-var emergency-threshold uint u5000000) ;; 5 STX threshold for emergency requests

;; Member management functions
(define-public (register-member (username (string-ascii 50)) (bio (string-ascii 200)))
  (let ((caller tx-sender))
    (asserts! (is-none (map-get? members caller)) ERR-ALREADY-MEMBER)
    (map-set members caller {
      username: username,
      bio: bio,
      reputation-score: u100, ;; Starting reputation
      total-contributed: u0,
      join-block: stacks-block-height,
      active: true
    })
    (var-set total-members (+ (var-get total-members) u1))
    (ok true)
  )
)

(define-public (update-member-info (new-bio (string-ascii 200)))
  (let ((caller tx-sender)
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER)))
    (map-set members caller (merge member-data { bio: new-bio }))
    (ok true)
  )
)

(define-public (deactivate-member)
  (let ((caller tx-sender)
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER)))
    (map-set members caller (merge member-data { active: false }))
    (ok true)
  )
)

;; Funding functions
(define-public (contribute-funds (amount uint))
  (let ((caller tx-sender)
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER)))
    (asserts! (>= amount MIN-CONTRIBUTION) ERR-INVALID-AMOUNT)
    (try! (stx-transfer? amount caller (as-contract tx-sender)))
    (map-set members caller (merge member-data {
      total-contributed: (+ (get total-contributed member-data) amount),
      reputation-score: (+ (get reputation-score member-data) (/ amount u100000))
    }))
    (var-set total-fund-balance (+ (var-get total-fund-balance) amount))
    (ok amount)
  )
)

;; Proposal management functions
(define-public (submit-proposal (title (string-ascii 100)) (description (string-ascii 500)) (amount uint))
  (let ((caller tx-sender)
        (proposal-id (+ (var-get total-proposals) u1))
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER)))
    (asserts! (get active member-data) ERR-NOT-AUTHORIZED)
    (asserts! (>= amount MIN-PROPOSAL-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (<= amount (var-get total-fund-balance)) ERR-INSUFFICIENT-FUNDS)
    (map-set proposals proposal-id {
      proposer: caller,
      title: title,
      description: description,
      amount-requested: amount,
      votes-for: u0,
      votes-against: u0,
      created-at: stacks-block-height,
      voting-ends: (+ stacks-block-height VOTING-DURATION),
      executed: false,
      approved: false
    })
    (var-set total-proposals proposal-id)
    (ok proposal-id)
  )
)

(define-public (cast-vote (proposal-id uint) (vote-for bool))
  (let ((caller tx-sender)
        (proposal-data (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER)))
    (asserts! (get active member-data) ERR-NOT-AUTHORIZED)
    (asserts! (<= stacks-block-height (get voting-ends proposal-data)) ERR-VOTING-ENDED)
    (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: caller })) ERR-ALREADY-VOTED)
    (map-set proposal-votes { proposal-id: proposal-id, voter: caller } {
      vote: vote-for,
      block-height: stacks-block-height
    })
    (if vote-for
      (map-set proposals proposal-id (merge proposal-data {
        votes-for: (+ (get votes-for proposal-data) u1)
      }))
      (map-set proposals proposal-id (merge proposal-data {
        votes-against: (+ (get votes-against proposal-data) u1)
      }))
    )
    (ok true)
  )
)

(define-public (execute-proposal (proposal-id uint))
  (let ((caller tx-sender)
        (proposal-data (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND)))
    (asserts! (> stacks-block-height (get voting-ends proposal-data)) ERR-VOTING-ENDED)
    (asserts! (not (get executed proposal-data)) ERR-ALREADY-APPROVED)
    (asserts! (>= (get votes-for proposal-data) MIN-VOTES-REQUIRED) ERR-PROPOSAL-NOT-APPROVED)
    (asserts! (> (get votes-for proposal-data) (get votes-against proposal-data)) ERR-PROPOSAL-NOT-APPROVED)
    (let ((approved (> (get votes-for proposal-data) (get votes-against proposal-data))))
      (map-set proposals proposal-id (merge proposal-data {
        executed: true,
        approved: approved
      }))
      (if approved
        (begin
          (try! (as-contract (stx-transfer? (get amount-requested proposal-data) tx-sender (get proposer proposal-data))))
          (var-set total-fund-balance (- (var-get total-fund-balance) (get amount-requested proposal-data)))
          (ok true)
        )
        (ok false)
      )
    )
  )
)

;; Support request functions
(define-public (request-support (reason (string-ascii 300)) (amount uint) (urgent bool))
  (let ((caller tx-sender)
        (request-id (+ (var-get total-support-requests) u1))
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER)))
    (asserts! (get active member-data) ERR-NOT-AUTHORIZED)
    (asserts! (<= amount MAX-SUPPORT-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (<= amount (var-get total-fund-balance)) ERR-INSUFFICIENT-FUNDS)
    (map-set support-requests request-id {
      requester: caller,
      reason: reason,
      amount-requested: amount,
      approvals: u0,
      created-at: stacks-block-height,
      distributed: false,
      urgent: urgent
    })
    (var-set total-support-requests request-id)
    (ok request-id)
  )
)

(define-public (approve-support (request-id uint))
  (let ((caller tx-sender)
        (request-data (unwrap! (map-get? support-requests request-id) ERR-SUPPORT-REQUEST-NOT-FOUND))
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER)))
    (asserts! (get active member-data) ERR-NOT-AUTHORIZED)
    (asserts! (not (get distributed request-data)) ERR-ALREADY-APPROVED)
    (asserts! (is-none (map-get? support-approvals { request-id: request-id, approver: caller })) ERR-ALREADY-APPROVED)
    (map-set support-approvals { request-id: request-id, approver: caller } {
      approved: true,
      block-height: stacks-block-height
    })
    (map-set support-requests request-id (merge request-data {
      approvals: (+ (get approvals request-data) u1)
    }))
    (ok true)
  )
)

(define-public (distribute-support (request-id uint))
  (let ((caller tx-sender)
        (request-data (unwrap! (map-get? support-requests request-id) ERR-SUPPORT-REQUEST-NOT-FOUND)))
    (asserts! (not (get distributed request-data)) ERR-ALREADY-APPROVED)
    (let ((required-approvals (if (get urgent request-data) u2 u3)))
      (asserts! (>= (get approvals request-data) required-approvals) ERR-PROPOSAL-NOT-APPROVED)
      (try! (as-contract (stx-transfer? (get amount-requested request-data) tx-sender (get requester request-data))))
      (map-set support-requests request-id (merge request-data { distributed: true }))
      (var-set total-fund-balance (- (var-get total-fund-balance) (get amount-requested request-data)))
      ;; Increase requester's reputation
      (let ((requester-data (unwrap! (map-get? members (get requester request-data)) ERR-NOT-MEMBER)))
        (map-set members (get requester request-data) (merge requester-data {
          reputation-score: (+ (get reputation-score requester-data) u10)
        }))
      )
      (ok true)
    )
  )
)

;; Emergency functions (contract owner only)
(define-public (emergency-withdraw (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= amount (var-get total-fund-balance)) ERR-INSUFFICIENT-FUNDS)
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (var-set total-fund-balance (- (var-get total-fund-balance) amount))
    (ok true)
  )
)

(define-public (update-emergency-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set emergency-threshold new-threshold)
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-member-info (member principal))
  (map-get? members member)
)

(define-read-only (get-proposal-details (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-support-request-details (request-id uint))
  (map-get? support-requests request-id)
)

(define-read-only (get-fund-balance)
  (var-get total-fund-balance)
)

(define-read-only (get-total-members)
  (var-get total-members)
)

(define-read-only (get-total-proposals)
  (var-get total-proposals)
)

(define-read-only (get-total-support-requests)
  (var-get total-support-requests)
)

(define-read-only (get-member-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-support-approval (request-id uint) (approver principal))
  (map-get? support-approvals { request-id: request-id, approver: approver })
)

(define-read-only (is-proposal-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data (and 
      (<= stacks-block-height (get voting-ends proposal-data))
      (not (get executed proposal-data))
    )
    false
  )
)

(define-read-only (get-contract-info)
  {
    total-members: (var-get total-members),
    total-proposals: (var-get total-proposals),
    total-support-requests: (var-get total-support-requests),
    fund-balance: (var-get total-fund-balance),
    emergency-threshold: (var-get emergency-threshold),
    contract-owner: CONTRACT-OWNER
  }
)

;; title: mind-dao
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

