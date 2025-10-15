import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const subscriber = accounts.get("wallet_1")!;
const merchant = accounts.get("wallet_2")!;

const contractName = "recurring-subscription-payment";

describe("Recurring Subscription Payment Contract", () => {
  beforeEach(() => {
    simnet.setEpoch("3.0");
  });

  describe("Create Subscription", () => {
    it("should create a new subscription successfully", () => {
      const startTime = 1700000000;
      const amount = 1000000; // 1 STX in microSTX
      const interval = 2592000; // 30 days in seconds

      const { result } = simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(amount),
          Cl.uint(interval),
          Cl.uint(startTime),
        ],
        subscriber
      );

      expect(result).toBeOk(Cl.uint(0)); // First subscription ID is 0
    });

    it("should fail to create subscription with invalid interval", () => {
      const startTime = 1700000000;
      const amount = 1000000;
      const interval = 3000; // Less than 1 hour (3600 seconds)

      const { result } = simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(amount),
          Cl.uint(interval),
          Cl.uint(startTime),
        ],
        subscriber
      );

      expect(result).toBeErr(Cl.uint(107)); // err-invalid-interval
    });

    it("should fail with zero start time", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(1000000),
          Cl.uint(86400),
          Cl.uint(0),
        ],
        subscriber
      );

      expect(result).toBeErr(Cl.uint(108)); // err-invalid-timestamp
    });
  });

  describe("Process Payment", () => {
    beforeEach(() => {
      // Create a subscription first
      simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(1000000),
          Cl.uint(86400), // 1 day interval
          Cl.uint(1700000000),
        ],
        subscriber
      );
    });

    it("should process payment when due", () => {
      const currentTime = 1700086400; // 1 day after start

      const { result } = simnet.callPublicFn(
        contractName,
        "process-payment",
        [Cl.uint(0), Cl.uint(currentTime)],
        subscriber
      );

      expect(result).toBeOk(Cl.bool(true));
    });

    it("should fail when payment not due yet", () => {
      const currentTime = 1700043200; // 12 hours after start

      const { result } = simnet.callPublicFn(
        contractName,
        "process-payment",
        [Cl.uint(0), Cl.uint(currentTime)],
        subscriber
      );

      expect(result).toBeErr(Cl.uint(105)); // err-not-due
    });

    it("should fail for non-existent subscription", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "process-payment",
        [Cl.uint(999), Cl.uint(1700086400)],
        subscriber
      );

      expect(result).toBeErr(Cl.uint(101)); // err-not-found
    });
  });

  describe("Cancel and Reactivate Subscription", () => {
    beforeEach(() => {
      simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(1000000),
          Cl.uint(86400),
          Cl.uint(1700000000),
        ],
        subscriber
      );
    });

    it("should allow subscriber to cancel subscription", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "cancel-subscription",
        [Cl.uint(0)],
        subscriber
      );

      expect(result).toBeOk(Cl.bool(true));

      // Verify subscription is inactive
      const subscription = simnet.callReadOnlyFn(
        contractName,
        "get-subscription",
        [Cl.uint(0)],
        subscriber
      );

      expect(subscription.result).toBeSome(
        Cl.tuple({
          subscriber: Cl.principal(subscriber),
          merchant: Cl.principal(merchant),
          amount: Cl.uint(1000000),
          interval: Cl.uint(86400),
          "start-time": Cl.uint(1700000000),
          "last-payment-time": Cl.uint(1700000000),
          "next-payment-time": Cl.uint(1700086400),
          "is-active": Cl.bool(false),
          "total-payments": Cl.uint(0),
        })
      );
    });

    it("should fail when non-subscriber tries to cancel", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "cancel-subscription",
        [Cl.uint(0)],
        merchant // Merchant trying to cancel
      );

      expect(result).toBeErr(Cl.uint(103)); // err-unauthorized
    });

    it("should reactivate cancelled subscription", () => {
      // First cancel
      simnet.callPublicFn(
        contractName,
        "cancel-subscription",
        [Cl.uint(0)],
        subscriber
      );

      // Then reactivate
      const { result } = simnet.callPublicFn(
        contractName,
        "reactivate-subscription",
        [Cl.uint(0), Cl.uint(1700100000)],
        subscriber
      );

      expect(result).toBeOk(Cl.bool(true));
    });
  });

  describe("Update Subscription", () => {
    beforeEach(() => {
      simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(1000000),
          Cl.uint(86400),
          Cl.uint(1700000000),
        ],
        subscriber
      );
    });

    it("should allow merchant to update amount", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "update-subscription-amount",
        [Cl.uint(0), Cl.uint(2000000)],
        merchant
      );

      expect(result).toBeOk(Cl.bool(true));
    });

    it("should fail when non-merchant tries to update amount", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "update-subscription-amount",
        [Cl.uint(0), Cl.uint(2000000)],
        subscriber
      );

      expect(result).toBeErr(Cl.uint(103)); // err-unauthorized
    });
  });

  describe("Read-Only Functions", () => {
    it("should get subscription details", () => {
      simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(1000000),
          Cl.uint(86400),
          Cl.uint(1700000000),
        ],
        subscriber
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-subscription",
        [Cl.uint(0)],
        subscriber
      );

      expect(result).toBeSome(
        Cl.tuple({
          subscriber: Cl.principal(subscriber),
          merchant: Cl.principal(merchant),
          amount: Cl.uint(1000000),
          interval: Cl.uint(86400),
          "start-time": Cl.uint(1700000000),
          "last-payment-time": Cl.uint(1700000000),
          "next-payment-time": Cl.uint(1700086400),
          "is-active": Cl.bool(true),
          "total-payments": Cl.uint(0),
        })
      );
    });

    it("should check if payment is due", () => {
      simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(1000000),
          Cl.uint(86400),
          Cl.uint(1700000000),
        ],
        subscriber
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "is-payment-due",
        [Cl.uint(0), Cl.uint(1700086400)],
        subscriber
      );

      expect(result).toBeBool(true);
    });

    it("should calculate missed payments", () => {
      simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(1000000),
          Cl.uint(86400),
          Cl.uint(1700000000),
        ],
        subscriber
      );

      // 3 days later
      const { result } = simnet.callReadOnlyFn(
        contractName,
        "calculate-missed-payments",
        [Cl.uint(0), Cl.uint(1700259200)],
        subscriber
      );

      expect(result).toBeOk(Cl.uint(3)); // 3 missed payments
    });
  });

  describe("Process Multiple Payments", () => {
    beforeEach(() => {
      simnet.callPublicFn(
        contractName,
        "create-subscription",
        [
          Cl.principal(merchant),
          Cl.uint(1000000),
          Cl.uint(86400),
          Cl.uint(1700000000),
        ],
        subscriber
      );
    });

    it("should process multiple missed payments at once", () => {
      // 3 days later, pay for all 3
      const { result } = simnet.callPublicFn(
        contractName,
        "process-multiple-payments",
        [Cl.uint(0), Cl.uint(1700259200), Cl.uint(3)],
        subscriber
      );

      expect(result).toBeOk(Cl.bool(true));
    });
  });
});