#!/bin/bash
#This is my attempt at the idempotent script

#This makes the shell exit  whenever any command in the script returns a non zero status
set -e

REGION="us-east-1"

VPC_CIDR="10.0.0.0/16"
PUBLIC_SUBNET_CIDR="10.0.1.0/24"
PRIVATE_SUBNET_CIDR="10.0.2.0/24"

echo "Starting deployment"

#1. VPC

#VPC_ID$(...)runs the command inside () and saves it into variable VPC_ID
#aws ec2 describe-vpcs: This asks Amazon Web Services (AWS) to look up your Virtual Private Clouds (VPCs)
#--filters "Name=tag:Name,Values=l2c-vpc": This narrows down the search. It tells AWS to only look for the network that has a text tag where the Key is "Name" and the Value is "l2c-vpc"
#--query "Vpcs[0].VpcId": This filters the raw data. AWS returns a lot of information, but this tells it to grab only the first matching network [0] and pull out just its ID string (e.g., vpc-0123456789abcdef0)
#--output text: This forces AWS to output the final answer as clean, plain text instead of structured code (JSON), making it easy for the script to read
VPC_ID=$(aws ec2 describe-vpcs \
	--filters "Name=tag:Name,Values=l2c-vpc" \
	--query "Vpcs[0].VpcId" \
	--output text)

# Creates vpc if one doesn't exist
if [ "$VPC_ID" = "None" ]; then
	echo "Creating VPC..."

	VPC_ID=$(aws ec2 create-vpc \
		--cidr-block $VPC_CIDR \
		--query "Vpc.VpcId" \
		--output text)

	aws ec2 create-tags \
		--resources $VPC_ID \
		--tags Key=Name,Value=l2c-vpc
fi

IGW_ID=$(aws ec2 describe-internet-gateways \
    --filters "Name=tag:Name,Values=l2c-igw" \
    --query "InternetGateways[0].InternetGatewayId" \
    --output text)

#Creates an internet gatweway, mostly for the public subnet
if [ "$IGW_ID" = "None" ]; then

    echo "Creating Internet Gateway..."

    IGW_ID=$(aws ec2 create-internet-gateway \
        --query "InternetGateway.InternetGatewayId" \
        --output text)


    aws ec2 create-tags \
        --resources "$IGW_ID" \
        --tags Key=Name,Value=l2c-igw


    aws ec2 attach-internet-gateway \
        --internet-gateway-id "$IGW_ID" \
        --vpc-id "$VPC_ID"

fi

PUBLIC_RT=$(aws ec2 describe-route-tables \
    --filters "Name=tag:Name,Values=l2c-public-route-table" \
    --query "RouteTables[0].RouteTableId" \
    --output text)


if [ "$PUBLIC_RT" = "None" ]; then

    echo "Creating public route table..."

    PUBLIC_RT=$(aws ec2 create-route-table \
        --vpc-id "$VPC_ID" \
        --query "RouteTable.RouteTableId" \
        --output text)


    aws ec2 create-tags \
        --resources "$PUBLIC_RT" \
        --tags Key=Name,Value=l2c-public-route-table

fi

aws ec2 create-route \
    --route-table-id "$PUBLIC_RT" \
    --destination-cidr-block 0.0.0.0/0 \
    --gateway-id "$IGW_ID" \
    || true

#2. Public subnet

#Checks if subnet named l2c-public-subnet exists
PUBLIC_SUBNET=$(aws ec2 describe-subnets \
	--filters "Name=tag:Name,Values=l2c-public-subnet" \
	--query "Subnets[0].SubnetId" \
	--output text)

#If it doesn't exist make one
if [ "$PUBLIC_SUBNET" = "None" ]; then
	echo "Creating public subnet..."
	PUBLIC_SUBNET=$(aws ec2 create-subnet \
		--vpc-id $VPC_ID \
		--cidr-block $PUBLIC_SUBNET_CIDR \
		--query "Subnet.SubnetId" \
		--output text)

	aws ec2 create-tags \
		--resources $PUBLIC_SUBNET \
		--tags Key=Name,Value=l2c-public-subnet
fi

#Creates an association between the route table and public subnet
ASSOCIATION=$(aws ec2 describe-route-tables \
    --route-table-ids "$PUBLIC_RT" \
    --query "RouteTables[0].Associations[?SubnetId=='$PUBLIC_SUBNET'].RouteTableAssociationId" \
    --output text)


if [ "$ASSOCIATION" = "None" ]; then

    echo "Associating public subnet..."

    aws ec2 associate-route-table \
        --route-table-id "$PUBLIC_RT" \
        --subnet-id "$PUBLIC_SUBNET"

fi

#3. Private Subnet

PRIVATE_SUBNET=$(aws ec2 describe-subnets \
--filters "Name=tag:Name,Values=l2c-private-subnet" \
--query "Subnets[0].SubnetId" \
--output text)


if [ "$PRIVATE_SUBNET" = "None" ]; then

PRIVATE_SUBNET=$(aws ec2 create-subnet \
--vpc-id $VPC_ID \
--cidr-block $PRIVATE_SUBNET_CIDR \
--query "Subnet.SubnetId" \
--output text)

aws ec2 create-tags \
--resources $PRIVATE_SUBNET \
--tags Key=Name,Value=l2c-private-subnet

fi

#4. Security Groups

#Creates two security groups for the api and database

#Checks if api security group exists
API_SG=$(aws ec2 describe-security-groups \
    --filters "Name=group-name,Values=l2c-api-sg" \
    --query "SecurityGroups[0].GroupId" \
    --output text)

if [ "$API_SG" = "None" ]; then
    API_SG=$(aws ec2 create-security-group \
        --group-name l2c-api-sg \
        --description "API server security group" \
        --vpc-id "$VPC_ID" \
        --query GroupId \
        --output text)
fi

#Checks if db security group exists
DB_SG=$(aws ec2 describe-security-groups \
	--filters "Name=group-name,Values=l2c-db-sg" \
	--query "SecurityGroups[0].GroupId" \
	--output text)

if [ "$DB_SG" = "None" ]; then
DB_SG=$(aws ec2 create-security-group \
	--group-name l2c-db-sg \
	--description "Private database security group" \
	--vpc-id $VPC_ID \
	--query GroupId \
	--output text)
fi

# API allows HTTPS and SSH
#Http isn't being allowed since lab needs 443
aws ec2 authorize-security-group-ingress \
--group-id $API_SG \
--protocol tcp \
--port 443 \
--cidr 0.0.0.0/0 || true

#Why is this not all addresses?, YOUR_IP is even defined
aws ec2 authorize-security-group-ingress \
--group-id $API_SG \
--protocol tcp \
--port 22 \
--cidr 0.0.0.0/0 || true #Gonna allow 0.0.0.0/0 even though doing YOUR_IP/32 is better and safer

# Database only accepts PostgreSQL from API

aws ec2 authorize-security-group-ingress \
--group-id $DB_SG \
--protocol tcp \
--port 5432 \
--source-group $API_SG || true

#5. EC2 instances

echo "Launching API instance"

#Check if api EC2 exists

API_EC2=$(aws ec2 describe-instances \
    --filters \
        "Name=tag:Name,Values=l2c-api-ec2" \
        "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query "Reservations[0].Instances[0].InstanceId" \
    --output text)

#Create EC2 if not found
if [ "$API_EC2" = "None" ]; then
	API_EC2=$(aws ec2 run-instances \
		--image-id ami-0b6d9d3d33ba97d99 \
		--instance-type t3.micro \
		--key-name fastapi_tut_key \
		--subnet-id "$PUBLIC_SUBNET" \
		--security-group-ids "$API_SG" \
		--associate-public-ip-address \
		--user-data file://api-bootstrap.sh \
		--query "Instances[0].InstanceId" \
		--output text)

	aws ec2 create-tags \
		--resources $API_EC2 \
		--tags Key=Name,Value=l2c-api-ec2

fi


echo "Launching database instance"

DB_EC2=$(aws ec2 describe-instances \
	--filters \
	"Name=tag:Name,Values=l2c-db-ec2" \
	"Name=instance-state-name,Values=pending,running,stopping,stopped" \
	--query "Reservations[0].Instances[0].InstanceId" \
	--output text)

#Create Ec2 if not found
if [ "$DB_EC2" = "None" ]; then
	DB_EC2=$(aws ec2 run-instances \
		--image-id ami-0b6d9d3d33ba97d99 \
		--instance-type t3.small \
		--key-name fastapi_tut_key \
		--subnet-id "$PRIVATE_SUBNET" \
		--security-group-ids "$DB_SG" \
		--user-data file://db-bootstrap.sh \
		--query "Instances[0].InstanceId" \
		--output text)
	aws ec2 create-tags \
		--resources $DB_EC2 \
		--tags Key=Name,Value=l2c-db-ec2
fi

#6. Install software

echo "
API VM:
- install python 3.12
- install uv
- clone journal-starter
- create .env
- install nginx
- configure TLS

DB VM:
- install PostgreSQL
- create career_journal database
- run schema migrations
"


echo "Deployment complete"
