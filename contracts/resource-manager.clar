;; AgroDAO Resource Manager Contract
;; Manages shared agricultural resources, equipment booking, and resource allocation for cooperative members

;; Constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_NOT_FOUND (err u201))
(define-constant ERR_INVALID_MEMBER (err u202))
(define-constant ERR_RESOURCE_UNAVAILABLE (err u203))
(define-constant ERR_BOOKING_CONFLICT (err u204))
(define-constant ERR_INVALID_DATES (err u205))
(define-constant ERR_ALREADY_EXISTS (err u206))
(define-constant ERR_INSUFFICIENT_BALANCE (err u207))
(define-constant ERR_RESOURCE_IN_USE (err u208))
(define-constant ERR_INVALID_RESOURCE_TYPE (err u209))

;; Data Variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-resource-id uint u1)
(define-data-var next-booking-id uint u1)
(define-data-var total-resources uint u0)
(define-data-var maintenance-fund uint u0)

;; Resource Types
(define-constant RESOURCE_TYPE_EQUIPMENT u1) ;; Tractors, harvesters, etc.
(define-constant RESOURCE_TYPE_STORAGE u2) ;; Silos, warehouses
(define-constant RESOURCE_TYPE_FACILITY u3) ;; Processing plants, drying facilities
(define-constant RESOURCE_TYPE_TRANSPORT u4) ;; Trucks, trailers
(define-constant RESOURCE_TYPE_LAND u5) ;; Shared fields, grazing areas

;; Resource Status
(define-constant RESOURCE_STATUS_AVAILABLE u1)
(define-constant RESOURCE_STATUS_BOOKED u2)
(define-constant RESOURCE_STATUS_IN_USE u3)
(define-constant RESOURCE_STATUS_MAINTENANCE u4)
(define-constant RESOURCE_STATUS_RETIRED u5)

;; Booking Status
(define-constant BOOKING_STATUS_PENDING u1)
(define-constant BOOKING_STATUS_CONFIRMED u2)
(define-constant BOOKING_STATUS_ACTIVE u3)
(define-constant BOOKING_STATUS_COMPLETED u4)
(define-constant BOOKING_STATUS_CANCELLED u5)

;; Data Maps
(define-map resources
  { resource-id: uint }
  {
    name: (string-ascii 128),
    resource-type: uint,
    owner: principal,
    hourly-rate: uint, ;; Cost per hour in microSTX
    capacity: uint, ;; Varies by resource type
    location: (string-ascii 256),
    status: uint,
    total-bookings: uint,
    total-revenue: uint,
    maintenance-cost: uint,
    created-at: uint
  }
)

(define-map bookings
  { booking-id: uint }
  {
    resource-id: uint,
    user: principal,
    start-time: uint,
    end-time: uint,
    total-cost: uint,
    status: uint,
    purpose: (string-ascii 256),
    created-at: uint,
    completed-at: (optional uint)
  }
)

(define-map resource-availability
  { resource-id: uint, date: uint }
  { 
    booked-hours: uint,
    available-hours: uint,
    bookings: (list 10 uint)
  }
)

(define-map member-balances
  { member: principal }
  { balance: uint, total-spent: uint, total-earned: uint }
)

(define-map resource-maintenance
  { resource-id: uint }
  {
    last-maintenance: uint,
    next-maintenance: uint,
    maintenance-hours: uint,
    maintenance-cost: uint
  }
)

;; Authorization Functions
(define-private (is-contract-owner)
  (is-eq tx-sender (var-get contract-owner))
)

(define-private (is-resource-owner (resource-id uint))
  (match (map-get? resources { resource-id: resource-id })
    resource (is-eq tx-sender (get owner resource))
    false
  )
)

(define-private (is-valid-member (member principal))
  ;; In a full implementation, this would check with the DAO governance contract
  ;; For now, we'll assume any non-zero address is valid
  (not (is-eq member 'SP000000000000000000002Q6VF78))
)

;; Resource Management Functions
(define-public (register-resource
  (name (string-ascii 128))
  (resource-type uint)
  (hourly-rate uint)
  (capacity uint)
  (location (string-ascii 256))
)
  (let (
    (resource-id (var-get next-resource-id))
  )
    (asserts! (is-valid-member tx-sender) ERR_INVALID_MEMBER)
    (asserts! (<= resource-type RESOURCE_TYPE_LAND) ERR_INVALID_RESOURCE_TYPE)
    
    (map-set resources
      { resource-id: resource-id }
      {
        name: name,
        resource-type: resource-type,
        owner: tx-sender,
        hourly-rate: hourly-rate,
        capacity: capacity,
        location: location,
        status: RESOURCE_STATUS_AVAILABLE,
        total-bookings: u0,
        total-revenue: u0,
        maintenance-cost: u0,
        created-at: stacks-block-height
      }
    )
    
    ;; Initialize maintenance schedule
    (map-set resource-maintenance
      { resource-id: resource-id }
      {
        last-maintenance: stacks-block-height,
        next-maintenance: (+ stacks-block-height u144), ;; ~1 day
        maintenance-hours: u0,
        maintenance-cost: u0
      }
    )
    
    (var-set next-resource-id (+ resource-id u1))
    (var-set total-resources (+ (var-get total-resources) u1))
    
    (ok resource-id)
  )
)

(define-public (update-resource-status (resource-id uint) (new-status uint))
  (let (
    (resource (unwrap! (map-get? resources { resource-id: resource-id }) ERR_NOT_FOUND))
  )
    (asserts! (or (is-resource-owner resource-id) (is-contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (<= new-status RESOURCE_STATUS_RETIRED) ERR_INVALID_RESOURCE_TYPE)
    
    (map-set resources
      { resource-id: resource-id }
      (merge resource { status: new-status })
    )
    
    (ok true)
  )
)

(define-public (update-resource-pricing (resource-id uint) (new-hourly-rate uint))
  (let (
    (resource (unwrap! (map-get? resources { resource-id: resource-id }) ERR_NOT_FOUND))
  )
    (asserts! (is-resource-owner resource-id) ERR_UNAUTHORIZED)
    
    (map-set resources
      { resource-id: resource-id }
      (merge resource { hourly-rate: new-hourly-rate })
    )
    
    (ok true)
  )
)

;; Booking Management Functions
(define-public (create-booking
  (resource-id uint)
  (start-time uint)
  (end-time uint)
  (purpose (string-ascii 256))
)
  (let (
    (resource (unwrap! (map-get? resources { resource-id: resource-id }) ERR_NOT_FOUND))
    (booking-id (var-get next-booking-id))
    (duration-hours (- end-time start-time))
    (total-cost (* duration-hours (get hourly-rate resource)))
    (member-balance (get-member-balance tx-sender))
  )
    (asserts! (is-valid-member tx-sender) ERR_INVALID_MEMBER)
    (asserts! (is-eq (get status resource) RESOURCE_STATUS_AVAILABLE) ERR_RESOURCE_UNAVAILABLE)
    (asserts! (> end-time start-time) ERR_INVALID_DATES)
    (asserts! (>= member-balance total-cost) ERR_INSUFFICIENT_BALANCE)
    (asserts! (is-resource-available resource-id start-time end-time) ERR_BOOKING_CONFLICT)
    
    ;; Create the booking
    (map-set bookings
      { booking-id: booking-id }
      {
        resource-id: resource-id,
        user: tx-sender,
        start-time: start-time,
        end-time: end-time,
        total-cost: total-cost,
        status: BOOKING_STATUS_CONFIRMED,
        purpose: purpose,
        created-at: stacks-block-height,
        completed-at: none
      }
    )
    
    ;; Update member balance
    (unwrap-panic (update-member-balance tx-sender (- member-balance total-cost) total-cost u0))
    
    ;; Update resource booking count
    (map-set resources
      { resource-id: resource-id }
      (merge resource {
        total-bookings: (+ (get total-bookings resource) u1),
        total-revenue: (+ (get total-revenue resource) total-cost)
      })
    )
    
    ;; Update availability tracking
    (unwrap-panic (update-resource-availability resource-id start-time end-time booking-id))
    
    (var-set next-booking-id (+ booking-id u1))
    
    (ok booking-id)
  )
)

(define-public (cancel-booking (booking-id uint))
  (let (
    (booking (unwrap! (map-get? bookings { booking-id: booking-id }) ERR_NOT_FOUND))
    (refund-amount (get total-cost booking))
    (member-balance (get-member-balance (get user booking)))
  )
    (asserts! (is-eq tx-sender (get user booking)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status booking) BOOKING_STATUS_CONFIRMED) ERR_RESOURCE_IN_USE)
    (asserts! (> (get start-time booking) stacks-block-height) ERR_INVALID_DATES)
    
    ;; Update booking status
    (map-set bookings
      { booking-id: booking-id }
      (merge booking { status: BOOKING_STATUS_CANCELLED })
    )
    
    ;; Refund the member
    (unwrap-panic (update-member-balance (get user booking) (+ member-balance refund-amount) u0 u0))
    
    ;; Free up the resource availability
    (unwrap-panic (free-resource-availability (get resource-id booking) (get start-time booking) (get end-time booking)))
    
    (ok true)
  )
)

(define-public (complete-booking (booking-id uint))
  (let (
    (booking (unwrap! (map-get? bookings { booking-id: booking-id }) ERR_NOT_FOUND))
    (resource (unwrap! (map-get? resources { resource-id: (get resource-id booking) }) ERR_NOT_FOUND))
    (payment-amount (get total-cost booking))
    (owner-balance (get-member-balance (get owner resource)))
  )
    (asserts! (is-eq tx-sender (get user booking)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status booking) BOOKING_STATUS_CONFIRMED) ERR_RESOURCE_IN_USE)
    (asserts! (>= stacks-block-height (get end-time booking)) ERR_INVALID_DATES)
    
    ;; Mark booking as completed
    (map-set bookings
      { booking-id: booking-id }
      (merge booking {
        status: BOOKING_STATUS_COMPLETED,
        completed-at: (some stacks-block-height)
      })
    )
    
    ;; Pay the resource owner (90% of the fee, 10% goes to maintenance fund)
    (let (
      (owner-payment (/ (* payment-amount u90) u100)) ;; 90%
      (maintenance-fee (- payment-amount owner-payment)) ;; 10%
    )
      (unwrap-panic (update-member-balance (get owner resource) (+ owner-balance owner-payment) u0 owner-payment))
      (var-set maintenance-fund (+ (var-get maintenance-fund) maintenance-fee))
    )
    
    (ok true)
  )
)

;; Member Balance Management
(define-public (deposit-funds (amount uint))
  (let (
    (current-balance (get-member-balance tx-sender))
  )
    (asserts! (is-valid-member tx-sender) ERR_INVALID_MEMBER)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (unwrap-panic (update-member-balance tx-sender (+ current-balance amount) u0 u0))
    (ok true)
  )
)

(define-public (withdraw-funds (amount uint))
  (let (
    (current-balance (get-member-balance tx-sender))
  )
    (asserts! (is-valid-member tx-sender) ERR_INVALID_MEMBER)
    (asserts! (>= current-balance amount) ERR_INSUFFICIENT_BALANCE)
    
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    (unwrap-panic (update-member-balance tx-sender (- current-balance amount) u0 u0))
    
    (ok true)
  )
)

;; Helper Functions
(define-private (get-member-balance (member principal))
  (match (map-get? member-balances { member: member })
    balance-data (get balance balance-data)
    u0
  )
)

(define-private (update-member-balance (member principal) (new-balance uint) (spent uint) (earned uint))
  (let (
    (current-data (default-to 
                   { balance: u0, total-spent: u0, total-earned: u0 }
                   (map-get? member-balances { member: member })))
  )
    (map-set member-balances
      { member: member }
      {
        balance: new-balance,
        total-spent: (+ (get total-spent current-data) spent),
        total-earned: (+ (get total-earned current-data) earned)
      }
    )
    (ok true)
  )
)

(define-private (is-resource-available (resource-id uint) (start-time uint) (end-time uint))
  ;; Simplified availability check - in a full implementation, this would check
  ;; against all existing bookings for overlaps
  (let (
    (resource (unwrap! (map-get? resources { resource-id: resource-id }) false))
  )
    (and 
      (is-eq (get status resource) RESOURCE_STATUS_AVAILABLE)
      (> end-time start-time)
      (> start-time stacks-block-height)
    )
  )
)

(define-private (update-resource-availability (resource-id uint) (start-time uint) (end-time uint) (booking-id uint))
  ;; Simplified implementation - would need more sophisticated date/time handling
  (let (
    (date-key (/ start-time u144)) ;; Simple date approximation
    (hours (- end-time start-time))
  )
    (map-set resource-availability
      { resource-id: resource-id, date: date-key }
      {
        booked-hours: hours,
        available-hours: (if (> u24 hours) (- u24 hours) u0), ;; 24 hours per day
        bookings: (list booking-id)
      }
    )
    (ok true)
  )
)

(define-private (free-resource-availability (resource-id uint) (start-time uint) (end-time uint))
  (let (
    (date-key (/ start-time u144))
    (hours (- end-time start-time))
  )
    ;; Reset availability for the time slot
    (map-set resource-availability
      { resource-id: resource-id, date: date-key }
      {
        booked-hours: u0,
        available-hours: u24,
        bookings: (list)
      }
    )
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-resource (resource-id uint))
  (map-get? resources { resource-id: resource-id })
)

(define-read-only (get-booking (booking-id uint))
  (map-get? bookings { booking-id: booking-id })
)

(define-read-only (get-member-balance-info (member principal))
  (map-get? member-balances { member: member })
)

(define-read-only (get-resource-availability-info (resource-id uint) (date uint))
  (map-get? resource-availability { resource-id: resource-id, date: date })
)

(define-read-only (get-resource-maintenance-info (resource-id uint))
  (map-get? resource-maintenance { resource-id: resource-id })
)

(define-read-only (get-system-stats)
  {
    total-resources: (var-get total-resources),
    total-bookings: (- (var-get next-booking-id) u1),
    maintenance-fund: (var-get maintenance-fund),
    active-resources: (count-active-resources)
  }
)

(define-private (count-active-resources)
  ;; Simplified count - would iterate through all resources in full implementation
  (var-get total-resources)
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

(define-public (emergency-cancel-booking (booking-id uint))
  (let (
    (booking (unwrap! (map-get? bookings { booking-id: booking-id }) ERR_NOT_FOUND))
  )
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    
    (map-set bookings
      { booking-id: booking-id }
      (merge booking { status: BOOKING_STATUS_CANCELLED })
    )
    
    (ok true)
  )
)
