```shell
bash $(pwd)/her_on-scripts-dev-env-setup/scripts/dev-env-setup-exec.sh git/git-sync-branch.sh master
```

```shell
cd her_on-scripts-dev-env-setup
bash <(git show origin/master:scripts/git/git-sync-branch.sh) master
cd ..
# make git-submodules-update
```
