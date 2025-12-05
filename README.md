# README

This serves as the parent folder for patch-submitted experiments.
- The `./scripts` sub-folder contains the main script for timestamping repo and submitting experiments at the current timestamp.
- The `./results` sub-folder contains experiment results sorted by the following rule:
```
./
|-- scripts/    # contains all scripts
    |-- src/        # source scripts
        |-- ...
    |-- exps/       # for each experiment
        |-- ...
    |-- memo.tsv    # centralized memo file
|-- results/    # contains all experiments
    |-- <repo-1>/
        |-- <git-hash-1>/
            |-- code/           # source code at the git hash
                |-- ...
            |-- <exp-1>/
                |-- <run-1>/    # output files for each run
                |-- ...
            |-- <exp-2>/
                |-- ...
        |-- <git-hash-2>/
            |-- ...
    |-- <repo-2>/
        |-- ...
```

## How to use



### Args

- <commit-hash> if not specified, defaults to the current commit (HEAD).
