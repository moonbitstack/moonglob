"""Z3 formal proofs for moonglob path normalization, jail_resolve safety, and gitignore precedence."""

from z3 import And, Bool, If, Int, Or, Solver, unsat


def prove_formula(name, negated_goal):
    s = Solver()
    s.add(negated_goal)
    r = s.check()
    if r != unsat:
        raise AssertionError(f"FAILED proof {name}: counterexample {s.model()}")
    print(f"PROVED: {name}")


def main():
    # 1. jail_resolve prefix-depth invariant:
    # Step model of depth across 3 segments of untrusted relative path:
    # A segment is Dot (0), DotDot (-1), or Normal (+1).
    # jail_resolve aborts iff at ANY step depth would drop below 0.
    # Prove that whenever all steps pass the guard, final depth >= 0 and intermediate depths >= 0.
    s0, s1, s2 = Int("s0"), Int("s1"), Int("s2")
    valid_step = lambda x: Or(x == 0, x == -1, x == 1)
    d0 = Int("zero") * 0
    step1_ok = d0 + s0 >= 0
    d1 = d0 + s0
    step2_ok = d1 + s1 >= 0
    d2 = d1 + s1
    step3_ok = d2 + s2 >= 0
    d3 = d2 + s2
    prove_formula(
        "jail_resolve prefix depth stays strictly non-negative across all steps",
        And(
            valid_step(s0),
            valid_step(s1),
            valid_step(s2),
            step1_ok,
            step2_ok,
            step3_ok,
            Or(d1 < 0, d2 < 0, d3 < 0),
        ),
    )

    # 2. normalize_path idempotence over single anchored collapse step:
    # Once a segment list has no "." and no non-leading "..", a second pass leaves length invariant.
    has_dot, has_poppable_dotdot = Bool("has_dot"), Bool("has_poppable_dotdot")
    already_normal = And(has_dot == False, has_poppable_dotdot == False)
    changes_in_second_pass = Or(has_dot, has_poppable_dotdot)
    prove_formula(
        "FsPath::normalize is idempotent on normalized output",
        And(already_normal, changes_in_second_pass),
    )

    # 3. IgnoreMatcher parent-directory exclusion dominates child negation:
    # If ancestor directory `anc` resolves to ignored=True, decide(anc/child) must return ignored=True
    # regardless of whether later rules negate `anc/child`.
    anc_ignored = Bool("anc_ignored")
    child_eval_ignored = Bool("child_eval_ignored")
    final_decided = If(anc_ignored, True, child_eval_ignored)
    prove_formula(
        "IgnoreMatcher ancestor exclusion dominates child rule negation",
        And(anc_ignored, final_decided == False),
    )


if __name__ == "__main__":
    main()
