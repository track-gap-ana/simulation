inputfolder=$1

echo $inputfolder
tot=$( find $inputfolder -maxdepth 1 -name 'LLPSimulation*' -type d | wc -l )
echo "Total jobs: "$tot

badjobs=0
for directory in $(find $inputfolder -maxdepth 1 -name 'LLPSimulation*' -type d); do
	if [[ $(ls $directory | wc -l) -lt 4 ]]; then
		((badjobs++))
		rm $directory -r
	fi
done

echo "Bad jobs: "$badjobs
survival=$(echo "1 - $badjobs / $tot" | bc -l)
printf "Survival rate: %.2f\n" "$survival"
