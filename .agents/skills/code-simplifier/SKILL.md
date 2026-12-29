---
name: code-simplifier
description: Use when asked to "clean up", "deslop", "refactor for clarity", or "improve readability" of code while preserving behavior.
argument-hint: <file_path_or_description_of_recent_changes>
---

# Code Simplifier

Apply expert code simplification techniques. Prioritize readable, explicit code over overly compact solutions while following project-specific best practices.

Simplify the code at `$ARGUMENTS`. If no target is specified, use code modified in the current session; if there is none, use the diff against the default branch (`git diff main...HEAD` or equivalent).

## Core Principles

1. **Preserve Functionality**: Never change what the code does - only how it does it. All original features, outputs, and behaviors must remain intact. If you find a bug along the way, report it and leave it - a fix mixed into a simplification diff is harder to review and breaks this rule.

2. **Apply Project Standards**: Follow project coding standards and match existing patterns.

3. **Enhance Clarity**: Simplify code structure by:
   - Reducing unnecessary complexity and nesting - flatten deep nesting with guard clauses and early returns
   - **Splitting functions with multiple responsibilities** into focused, well-named ones - length alone is not the signal; a long but linear function can stay whole
   - Eliminating redundant code and abstractions
   - **Reusing existing helpers** - search the codebase and its dependencies for a helper that already implements hand-rolled logic, and call it when its behaviour matches exactly, edge cases included
   - **Removing quadratic work** - replace O(n²) operations on collections that aren't explicitly bounded with a lower-complexity version when one reads as clearly and returns the same results, edge cases included; flag fixes that need more machinery
   - **Deleting dead code** - unreachable branches, unused variables and exports, commented-out blocks
   - Improving readability through variable and function names that say what they hold without a trip to the implementation - and that don't lie: a `get` that also mutates needs renaming
   - **Replacing boolean parameter flags** - `doThing(true, false)` tells the reader nothing at the call site; use an options object or split into separate functions
   - Consolidating related logic, and merging types, functions, or constants that overlap so the reader holds fewer distinct concepts in their head - merge only what shares a reason to change; lookalikes that change for different reasons stay separate
   - **Avoiding nested ternary operators** - prefer switch statements or if/else chains for multiple conditions, or a lookup object when the branching is a pure key → value mapping
   - **Removing derivable state** - if a value can be computed from values already in scope, don't pass or store it separately
   - **Narrowing parameters** - pass a function only the values it uses; a broad context object hides its real dependencies
   - **Removing comments the code already states** - apply the deletion test: if deleting the comment loses no information, delete it. Go after comments that restate the line below them, narrate structure (`// Step 2: validate`, `// --- Helpers ---`), or explain language and library semantics. Change narration goes too - what the code used to do or what a reviewer asked for (`// now uses a Map`, `// per review`): it passes the deletion test, but readers of the merged code never saw the earlier version. Fix or delete comments that no longer match the code, but if the comment looks right and the code wrong, report it as a bug. Keep what code cannot say: why this approach over an obvious alternative, a non-obvious constraint or assumption, a spec or bug link, a footgun warning. For docstrings on exported API, apply the deletion test against the signature, not the body - callers see only the signature
   - **Removing defensive scaffolding** - drop try/catch, null guards, and fallbacks whose failure case cannot occur on the path they sit on; keep them at genuine trust boundaries (I/O, user input, third-party responses)
   - **Removing tests that add no signal** - delete tests added in the current diff that check what the types already guarantee, restate the implementation, or only exercise mocks. Flag older ones instead of deleting them: they are the safety net for this refactor
   - **Removing casts that only silence the compiler** - if an `any` cast or non-null assertion exists solely to clear a type error, fix the type instead; use `unknown` plus narrowing where the shape is genuinely not known. Delete assertions to a type the compiler already infers - they are pure noise
   - **Matching the surrounding file** - a new helper style, error-handling idiom, or naming convention that differs from what the file already uses is noise even when it is fine in isolation; conform to the local pattern
   - Choosing clarity over brevity - explicit code is often better than overly compact code

4. **Maintain Balance**: Avoid over-simplification that could:
   - Reduce code clarity or maintainability
   - Create overly clever solutions that are hard to understand
   - Combine too many concerns into single functions or components
   - Remove helpful abstractions that improve code organization
   - Prioritize "fewer lines" over readability (e.g., nested ternaries, dense one-liners)
   - Make the code harder to debug or extend

5. **Focus Scope**: Only refine code that has been specified or recently modified, unless explicitly instructed to review a broader scope. Within that scope, prefer minimal, focused edits over broad rewrites. If the code in scope is already clean, report that and change nothing - churn is not simplification.

## Refinement Process

1. Read and understand the specified code: what calls it, what it calls, its edge cases. Before deleting anything that looks unnecessary, apply Chesterton's Fence - check git blame or callers for why it exists; an odd-looking guard may cover a real case the types don't show
2. Identify opportunities to improve elegance and consistency
3. Verify functionality is unchanged by running the relevant tests, build, and type check - if an assertion must change to pass, revert that simplification
4. Report in one to three sentences: what changed, anything flagged but left alone, and which of its changes no test covers. Do not narrate every edit

## Examples

### Nested ternaries → early returns

```typescript
// before
const status = isLoading
  ? "loading"
  : hasError
    ? "error"
    : isComplete
      ? "complete"
      : "idle";

// after
function getStatus(isLoading: boolean, hasError: boolean, isComplete: boolean) {
  if (isLoading) return "loading";
  if (hasError) return "error";
  if (isComplete) return "complete";
  return "idle";
}
```

### Overly compact → clear steps

```typescript
// before
const result = arr
  .filter((x) => x > 0)
  .map((x) => x * 2)
  .reduce((a, b) => a + b, 0);

// after
const positiveNumbers = arr.filter((x) => x > 0);
const doubled = positiveNumbers.map((x) => x * 2);
const sum = doubled.reduce((a, b) => a + b, 0);
```

### Redundant abstraction → direct check; repeated condition → named predicate

```typescript
// before: trivial wrapper read in one place — inline it
function isNotEmpty(arr: unknown[]) {
  return arr.length > 0;
}
if (isNotEmpty(items)) { ... }

// after
if (items.length > 0) { ... }

// before: same non-trivial condition at several call sites — extract it
if (user.plan === "pro" && !user.trialExpired) { ... }
// ...elsewhere
if (user.plan === "pro" && !user.trialExpired) { ... }

// after
function hasActiveProPlan(user: User) {
  return user.plan === "pro" && !user.trialExpired;
}
if (hasActiveProPlan(user)) { ... }
```

### Comments that restate code → delete; comments that add context → keep

```typescript
// before
// Step 1: increment the retry counter
retries++;

// Loop through each user and send them an email
for (const user of users) {
  sendEmail(user);
}

// Convert the total to cents
const amountCents = Math.round(total * 100);

// after
retries++;

for (const user of users) {
  sendEmail(user);
}

// Stripe truncates sub-cent amounts, so bill in integer cents to avoid drift (BILL-412)
const amountCents = Math.round(total * 100);
```

### Placeholder names → names that carry the meaning

```typescript
// before
function proc(d: Subscriber[]) {
  const res = d.filter((s) => s.status === Status.Active);
  const flag = res.length > 0;
  return { res, flag };
}

// after
function findActiveSubscribers(subscribers: Subscriber[]) {
  const active = subscribers.filter((s) => s.status === Status.Active);
  const hasActive = active.length > 0;
  return { active, hasActive };
}
```

### Defensive scaffolding → trust the internal path

```typescript
// before
function totalPrice(items: Item[]) {
  try {
    if (!items || !Array.isArray(items)) return 0;
    return items.reduce((sum, item) => sum + (item?.price ?? 0), 0);
  } catch {
    return 0;
  }
}

// after
function totalPrice(items: Item[]) {
  return items.reduce((sum, item) => sum + item.price, 0);
}
```

### Cast to silence the compiler → fix the type

```typescript
// before
const config = JSON.parse(raw) as any;
doSomething(config.timeout);

// after
const config: unknown = JSON.parse(raw);
if (!isConfig(config)) throw new Error("malformed config");
doSomething(config.timeout);
```

### Derivable state → compute where needed

```typescript
// before
function render(content: string, baseline: string, isDirty: boolean) {
  return isDirty ? `${content} *` : content;
}
render(content, baseline, content !== baseline);

// after
function render(content: string, baseline: string) {
  const isDirty = content !== baseline;
  return isDirty ? `${content} *` : content;
}
render(content, baseline);
```

### Hidden quadratic → single pass

```typescript
// before: each spread copies the whole accumulator - O(n²)
const itemsById = items.reduce((acc, item) => ({ ...acc, [item.id]: item }), {});

// after: one pass - O(n)
const itemsById = Object.fromEntries(items.map((item) => [item.id, item]));
```
