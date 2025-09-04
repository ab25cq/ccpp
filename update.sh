#!/bin/sh

export EDITOR=vin
git config --global user.email ab25cq@icloud.com
git config --global user.name ab25cq

#sh remove_all_build.sh

make clean

git add .

git init
git add README.md
git commit -m "first commit"
git branch -M main
git remote add origin git@github.com:ab25cq/ccpp.git
git push -u origin main

git remote add origin https://github.com/ab25cq/ccpp.git
git branch -M main
git push -u origin main

