gridfolder="/data/user/axelpo/LLP-data/grid/grid_may26_50000_events/"

# Get a list of all directories inside the main folder
folders=$(find "$gridfolder" -mindepth 1 -maxdepth 1 -type d)

# Iterate through each folder
for folder in $folders; do
    echo "Processing folder: $folder"
    python check_sim_set.py \
     -f $folder \
     --remove-bad \
     
done
