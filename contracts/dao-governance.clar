;; AgroDAO Governance Contract
;; Manages member registration, proposals, voting, and democratic decision-making for agricultural cooperatives

;; Constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_INVALID_MEMBER (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_PROPOSAL_EXPIRED (err u104))
(define-constant ERR_PROPOSAL_ACTIVE (err u105))
(define-constant ERR_ALREADY_VOTED (err u106))
(define-constant ERR_INSUFFICIENT_VOTING_POWER (err u107))
(define-constant ERR_INVALID_PROPOSAL_TYPE (err u108))
(define-constant ERR_PROPOSAL_NOT_PASSED (err u109))

;; Data Variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-proposal-id uint u1)
(define-data-var total-members uint u0)
(define-data-var dao-treasury uint u0)
(define-data-var minimum-voting-threshold uint u100) ;; 100 basis points = 1%

;; Member Types
(define-constant MEMBER_TYPE_FULL u1) ;; Full voting rights
(define-constant MEMBER_TYPE_ASSOCIATE u2) ;; Limited voting rights
(define-constant MEMBER_TYPE_CONTRIBUTOR u3) ;; Support role, no voting

;; Proposal Types
(define-constant PROPOSAL_TYPE_FINANCIAL u1)
(define-constant PROPOSAL_TYPE_OPERATIONAL u2)
(define-constant PROPOSAL_TYPE_STRATEGIC u3)
(define-constant PROPOSAL_TYPE_POLICY u4)

;; Proposal Status
(define-constant PROPOSAL_STATUS_ACTIVE u1)
(define-constant PROPOSAL_STATUS_PASSED u2)
(define-constant PROPOSAL_STATUS_REJECTED u3)
(define-constant PROPOSAL_STATUS_EXECUTED u4)
(define-constant PROPOSAL_STATUS_EXPIRED u5)

;; Data Maps
(define-map members
  { member: principal }
  {
    member-type: uint,
    farm-size: uint, ;; in hectares
    join-date: uint,
    voting-power: uint,
    contribution-score: uint,
    is-active: bool
  }
)

(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    title: (string-ascii 128),
    description: (string-ascii 512),
    proposal-type: uint,
    amount-requested: uint,
    voting-deadline: uint,
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    status: uint,
    execution-data: (optional (buff 1024))
  }
)

(define-map member-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, voting-power-used: uint, timestamp: uint }
)

(define-map member-list
  { index: uint }
  { member: principal }
)

;; Authorization Functions
(define-private (is-contract-owner)
  (is-eq tx-sender (var-get contract-owner))
)

(define-private (is-member (member principal))
  (is-some (map-get? members { member: member }))
)

(define-private (is-active-member (member principal))
  (match (map-get? members { member: member })
    member-data (get is-active member-data)
    false
  )
)

(define-private (get-member-voting-power (member principal))
  (match (map-get? members { member: member })
    member-data (get voting-power member-data)
    u0
  )
)

;; Member Management Functions
(define-public (register-member 
  (member principal) 
  (member-type uint) 
  (farm-size uint)
)
  (let (
    (current-members (var-get total-members))
    (voting-power (calculate-voting-power member-type farm-size))
  )
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (asserts! (not (is-member member)) ERR_ALREADY_EXISTS)
    (asserts! (<= member-type MEMBER_TYPE_CONTRIBUTOR) ERR_INVALID_MEMBER)
    
    (map-set members
      { member: member }
      {
        member-type: member-type,
        farm-size: farm-size,
        join-date: stacks-block-height,
        voting-power: voting-power,
        contribution-score: u0,
        is-active: true
      }
    )
    
    (map-set member-list
      { index: current-members }
      { member: member }
    )
    
    (var-set total-members (+ current-members u1))
    (ok true)
  )
)

(define-public (update-member-status (member principal) (is-active bool))
  (let (
    (member-data (unwrap! (map-get? members { member: member }) ERR_NOT_FOUND))
  )
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    
    (map-set members
      { member: member }
      (merge member-data { is-active: is-active })
    )
    (ok true)
  )
)

(define-public (update-contribution-score (member principal) (new-score uint))
  (let (
    (member-data (unwrap! (map-get? members { member: member }) ERR_NOT_FOUND))
    (new-voting-power (calculate-voting-power-with-contrib 
                      (get member-type member-data) 
                      (get farm-size member-data)
                      new-score))
  )
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    
    (map-set members
      { member: member }
      (merge member-data { 
        contribution-score: new-score,
        voting-power: new-voting-power 
      })
    )
    (ok true)
  )
)

;; Proposal Management Functions
(define-public (create-proposal
  (title (string-ascii 128))
  (description (string-ascii 512))
  (proposal-type uint)
  (amount-requested uint)
  (voting-period-blocks uint)
)
  (let (
    (proposal-id (var-get next-proposal-id))
    (voting-deadline (+ stacks-block-height voting-period-blocks))
  )
    (asserts! (is-active-member tx-sender) ERR_INVALID_MEMBER)
    (asserts! (<= proposal-type PROPOSAL_TYPE_POLICY) ERR_INVALID_PROPOSAL_TYPE)
    (asserts! (>= (get-member-voting-power tx-sender) (var-get minimum-voting-threshold)) ERR_INSUFFICIENT_VOTING_POWER)
    
    (map-set proposals
      { proposal-id: proposal-id }
      {
        proposer: tx-sender,
        title: title,
        description: description,
        proposal-type: proposal-type,
        amount-requested: amount-requested,
        voting-deadline: voting-deadline,
        votes-for: u0,
        votes-against: u0,
        total-voters: u0,
        status: PROPOSAL_STATUS_ACTIVE,
        execution-data: none
      }
    )
    
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let (
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_NOT_FOUND))
    (voter-power (get-member-voting-power tx-sender))
    (current-votes-for (get votes-for proposal))
    (current-votes-against (get votes-against proposal))
    (current-total-voters (get total-voters proposal))
  )
    (asserts! (is-active-member tx-sender) ERR_INVALID_MEMBER)
    (asserts! (is-eq (get status proposal) PROPOSAL_STATUS_ACTIVE) ERR_PROPOSAL_EXPIRED)
    (asserts! (<= stacks-block-height (get voting-deadline proposal)) ERR_PROPOSAL_EXPIRED)
    (asserts! (is-none (map-get? member-votes { proposal-id: proposal-id, voter: tx-sender })) ERR_ALREADY_VOTED)
    (asserts! (> voter-power u0) ERR_INSUFFICIENT_VOTING_POWER)
    
    ;; Record the vote
    (map-set member-votes
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote, voting-power-used: voter-power, timestamp: stacks-block-height }
    )
    
    ;; Update proposal vote counts
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal {
        votes-for: (if vote (+ current-votes-for voter-power) current-votes-for),
        votes-against: (if vote current-votes-against (+ current-votes-against voter-power)),
        total-voters: (+ current-total-voters u1)
      })
    )
    
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_NOT_FOUND))
    (total-voting-power (calculate-total-voting-power))
    (votes-for (get votes-for proposal))
    (votes-against (get votes-against proposal))
    (majority-threshold (/ total-voting-power u2))
  )
    (asserts! (is-active-member tx-sender) ERR_INVALID_MEMBER)
    (asserts! (is-eq (get status proposal) PROPOSAL_STATUS_ACTIVE) ERR_PROPOSAL_ACTIVE)
    (asserts! (> stacks-block-height (get voting-deadline proposal)) ERR_PROPOSAL_ACTIVE)
    
    (let (
      (new-status (if (> votes-for majority-threshold) PROPOSAL_STATUS_PASSED PROPOSAL_STATUS_REJECTED))
    )
      (map-set proposals
        { proposal-id: proposal-id }
        (merge proposal { status: new-status })
      )
      
      (ok new-status)
    )
  )
)

;; Treasury Management
(define-public (deposit-to-treasury (amount uint))
  (begin
    (asserts! (is-active-member tx-sender) ERR_INVALID_MEMBER)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set dao-treasury (+ (var-get dao-treasury) amount))
    (ok true)
  )
)

(define-public (execute-financial-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_NOT_FOUND))
    (amount (get amount-requested proposal))
  )
    (asserts! (is-active-member tx-sender) ERR_INVALID_MEMBER)
    (asserts! (is-eq (get status proposal) PROPOSAL_STATUS_PASSED) ERR_PROPOSAL_NOT_PASSED)
    (asserts! (is-eq (get proposal-type proposal) PROPOSAL_TYPE_FINANCIAL) ERR_INVALID_PROPOSAL_TYPE)
    (asserts! (>= (var-get dao-treasury) amount) ERR_INSUFFICIENT_VOTING_POWER)
    
    ;; Execute the financial transfer
    (try! (as-contract (stx-transfer? amount tx-sender (get proposer proposal))))
    (var-set dao-treasury (- (var-get dao-treasury) amount))
    
    ;; Mark as executed
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal { status: PROPOSAL_STATUS_EXECUTED })
    )
    
    (ok true)
  )
)

;; Helper Functions
(define-private (calculate-voting-power-with-contrib (member-type uint) (farm-size uint) (contribution-score uint))
  (let (
    (base-power (if (is-eq member-type MEMBER_TYPE_FULL) 
                    u100 
                    (if (is-eq member-type MEMBER_TYPE_ASSOCIATE) 
                        u50 
                        u0)))
    (size-bonus (if (< (/ farm-size u10) u50) (/ farm-size u10) u50)) ;; Max 50 bonus for farm size
  )
    (+ base-power size-bonus contribution-score)
  )
)

(define-private (calculate-voting-power (member-type uint) (farm-size uint))
  (calculate-voting-power-with-contrib member-type farm-size u0)
)

(define-private (calculate-total-voting-power)
  (fold sum-voting-power (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9) u0)
)

(define-private (sum-voting-power (index uint) (total uint))
  (match (map-get? member-list { index: index })
    member-entry
    (let ((member (get member member-entry)))
      (+ total (get-member-voting-power member))
    )
    total
  )
)

;; Read-only Functions
(define-read-only (get-member-info (member principal))
  (map-get? members { member: member })
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-member-vote (proposal-id uint) (voter principal))
  (map-get? member-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-dao-stats)
  {
    total-members: (var-get total-members),
    total-proposals: (- (var-get next-proposal-id) u1),
    treasury-balance: (var-get dao-treasury),
    total-voting-power: (calculate-total-voting-power)
  }
)

(define-read-only (is-proposal-passed (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal
    (let (
      (total-power (calculate-total-voting-power))
      (votes-for (get votes-for proposal))
      (majority-threshold (/ total-power u2))
    )
      (> votes-for majority-threshold)
    )
    false
  )
)

(define-read-only (get-contract-owner)
  (var-get contract-owner)
)

;; Admin Functions
(define-public (set-contract-owner (new-owner principal))
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

(define-public (set-minimum-voting-threshold (new-threshold uint))
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (var-set minimum-voting-threshold new-threshold)
    (ok true)
  )
)
