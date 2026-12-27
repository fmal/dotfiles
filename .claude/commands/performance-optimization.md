---
description: Analyze code for performance bottlenecks and optimization opportunities
argument-hint: <file_or_directory_path>
---

Analyze the code at `$ARGUMENTS` for performance bottlenecks and optimization opportunities.

If given a directory, start with entry points, hot paths and frequently called utilities. If given a file, include its dependencies. Rate each issue's impact (high/medium/low), weighing how often the code runs.

## Output Format

### Summary
Brief overview of the most critical issues found.

### Critical Issues (High Impact)
| Location | Issue | Recommendation |
|----------|-------|----------------|
| file:line | Description | Fix suggestion |

### Medium Priority Issues
| Location | Issue | Recommendation |
|----------|-------|----------------|
| file:line | Description | Fix suggestion |

### Low Priority / Micro-optimizations
Brief list of minor improvements (only if relevant).

### Questions
Any clarifying questions about usage patterns or constraints that would affect recommendations.
