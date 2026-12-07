// Task Manager CI/CD pipeline
//
//   Local:  build images, push them to Docker Hub and deploy with Docker
//           Compose on the Jenkins agent (university lab computer).
//   AWS:    Phase 1 - provision the EC2 instance with Terraform:
//           plan -> manual approval -> apply the saved plan -> verify.
//           Phase 2 - deploy the Docker Hub images to that instance with
//           Ansible and check the public URL (http://<public-ip>:8080).
//
// The AWS stages run after the local deployment, so a pending or rejected
// infrastructure approval never blocks the local deployment.

pipeline {
    agent {
        label 'rootless-user-agent'
    }

    options {
        timestamps()
        disableConcurrentBuilds()
    }

    environment {
        // ---------- Local deployment ----------
        DEPLOY_DIR = '/home/user/taskmanagement/Devops_Project'
        DOCKER_HOST = 'unix:///run/user/1001/docker.sock'

        // ---------- AWS / Terraform ----------
        TF_DIR = 'terraform'
        TF_PLAN_FILE = 'automated-ec2.tfplan'
        TF_BACKEND_KEY = 'task-manager/automated/terraform.tfstate'
        TF_IN_AUTOMATION = 'true'
        TF_INPUT = '0'
        EXPECTED_AWS_ACCOUNT_ID = '741796256799'
        AWS_REGION = 'ap-southeast-2'
        AWS_DEFAULT_REGION = 'ap-southeast-2'
        AWS_PAGER = ''

        // Two AWS identities:
        //   task-manager-aws       -> IAM user task-manager-jenkins (read-only:
        //                             init, plan, verify; cannot create anything)
        //   task-manager-aws-apply -> IAM user task-manager-terraform-apply
        //                             (used ONLY in the Apply stage, after approval)
        EXPECTED_PLAN_IAM_USER = 'task-manager-jenkins'
        EXPECTED_APPLY_IAM_USER = 'task-manager-terraform-apply'

        // EC2 instances this pipeline must never manage. If any of them shows
        // up in the Terraform state or plan, the build fails (space-separated).
        //   i-0916ecf82fe9db042 = taskmanagement-test (manually created, imported)
        //   i-0a4524131d207ffe2 = HB Assistant
        PROTECTED_INSTANCE_IDS = 'i-0916ecf82fe9db042 i-0a4524131d207ffe2'

        // ---------- AWS deployment (Phase 2: Ansible) ----------
        // Public Docker Hub images that the EC2 instance pulls.
        DOCKERHUB_NAMESPACE = 'vivushan'
        IMAGE_TAG = 'latest'
        EC2_APP_PORT = '8080'
        // 'true' loads database/seed.sql (test accounts with a PUBLIC password)
        // the first time MySQL starts on EC2. Keep 'false' on a public server.
        SEED_DEMO_DATA = 'false'
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
            }
        }

        // ================= Local Docker deployment =================

        stage('Local: Verify Docker') {
            steps {
                sh '''
                    set -eu

                    echo "Checking Jenkins user..."
                    whoami
                    id

                    echo "Checking rootless Docker socket..."
                    echo "$DOCKER_HOST"
                    test -S /run/user/1001/docker.sock

                    docker --version
                    docker compose version
                    docker info > /dev/null

                    echo "Docker connection successful"
                '''
            }
        }

        stage('Local: Verify Environment') {
            steps {
                sh '''
                    set -eu

                    test -f "$DEPLOY_DIR/.env" || {
                        echo "Deployment .env file missing"
                        exit 1
                    }

                    cd "$DEPLOY_DIR"

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        config --quiet

                    echo "Environment verified"
                '''
            }
        }

        stage('Local: Sync Deployment Directory') {
            steps {
                sh '''
                    set -eu

                    cd "$DEPLOY_DIR"

                    test -z "$(git status --porcelain)" || {
                        echo "Deployment directory has local changes"
                        exit 1
                    }

                    git fetch origin main
                    git merge --ff-only "$GIT_COMMIT"

                    echo "Deployment directory synchronized"
                '''
            }
        }

        stage('Local: Build Docker Images') {
            steps {
                sh '''
                    set -eu

                    cd "$DEPLOY_DIR"

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        build client server

                    echo "Docker images built successfully"
                '''
            }
        }

        stage('Local: Push Images to Docker Hub') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'docker-hub-creds',
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_TOKEN'
                    )
                ]) {
                    sh '''
                        set -eu
                        set +x

                        cd "$DEPLOY_DIR"

                        export DOCKER_CONFIG="$(mktemp -d)"
                        trap 'rm -rf "$DOCKER_CONFIG"' EXIT

                        printf '%s' "$DOCKER_TOKEN" |
                            docker login \
                                -u "$DOCKER_USER" \
                                --password-stdin

                        docker tag \
                            taskmanager-client:latest \
                            "$DOCKER_USER/taskmanager-client:latest"

                        docker tag \
                            taskmanager-server:latest \
                            "$DOCKER_USER/taskmanager-server:latest"

                        docker push \
                            "$DOCKER_USER/taskmanager-client:latest"

                        docker push \
                            "$DOCKER_USER/taskmanager-server:latest"

                        echo "Docker Hub images pushed successfully"
                    '''
                }
            }
        }

        stage('Local: Deploy (Docker Compose)') {
            steps {
                sh '''
                    set -eu

                    cd "$DEPLOY_DIR"

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        up -d --no-build

                    echo "Local deployment completed"
                '''
            }
        }

        stage('Local: Verify Deployment') {
            steps {
                sh '''
                    set -eu

                    cd "$DEPLOY_DIR"

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        ps

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        ps --status running

                    echo "Local deployment verification completed"
                '''
            }
        }

        // ============ AWS infrastructure (Phase 1: EC2 provisioning) ============

        stage('AWS: Terraform Init & Validate') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'task-manager-aws',
                        usernameVariable: 'AWS_ACCESS_KEY_ID',
                        passwordVariable: 'AWS_SECRET_ACCESS_KEY'
                    ),
                    file(
                        credentialsId: 'task-manager-tfvars',
                        variable: 'TF_VARS_FILE'
                    )
                ]) {
                    sh '''
                        set -eu
                        set +x

                        unset AWS_PROFILE AWS_DEFAULT_PROFILE
                        unset AWS_SESSION_TOKEN AWS_SECURITY_TOKEN

                        cd "$WORKSPACE/$TF_DIR"

                        echo "Checking tools..."
                        terraform version
                        aws --version
                        python3 --version

                        echo "Checking AWS account..."
                        IDENTITY="$(aws sts get-caller-identity --query '[Account,Arn]' --output text)"
                        set -- $IDENTITY
                        ACCOUNT_ID="$1"
                        CALLER_ARN="$2"
                        if [ "$ACCOUNT_ID" != "$EXPECTED_AWS_ACCOUNT_ID" ]; then
                            echo "ERROR: credentials belong to account $ACCOUNT_ID, expected $EXPECTED_AWS_ACCOUNT_ID"
                            exit 1
                        fi
                        case "$CALLER_ARN" in
                            *":user/$EXPECTED_PLAN_IAM_USER") ;;
                            *) echo "ERROR: plan credential is $CALLER_ARN, expected IAM user $EXPECTED_PLAN_IAM_USER"; exit 1 ;;
                        esac
                        echo "AWS account: $ACCOUNT_ID"
                        echo "AWS caller:  $CALLER_ARN"

                        echo "Checking AWS region..."
                        TFVARS_REGION="$(sed -n 's/^[[:space:]]*aws_region[[:space:]]*=[[:space:]]*"//p' "$TF_VARS_FILE" | cut -d'"' -f1)"
                        if [ -n "$TFVARS_REGION" ] && [ "$TFVARS_REGION" != "$AWS_REGION" ]; then
                            echo "ERROR: tfvars aws_region is $TFVARS_REGION, pipeline region is $AWS_REGION"
                            exit 1
                        fi
                        aws ec2 describe-availability-zones \
                            --query 'AvailabilityZones[0].RegionName' \
                            --output text
                        echo "AWS region:  $AWS_REGION"

                        echo "Terraform variables (non-secret):"
                        grep -E '^[[:space:]]*(aws_region|vpc_id|subnet_id|ami_id|instance_type|instance_name)[[:space:]]*=' "$TF_VARS_FILE" || true

                        echo "Checking that the separate backend key is configured..."
                        grep -E '^[[:space:]]*key[[:space:]]*=' backend.tf | grep -Fq "$TF_BACKEND_KEY" || {
                            echo "ERROR: backend.tf does not use $TF_BACKEND_KEY - refusing to touch any other state"
                            exit 1
                        }

                        echo "Initializing Terraform (separate S3 backend, no state migration)..."
                        terraform init -input=false -no-color -reconfigure

                        echo "Checking Terraform formatting..."
                        terraform fmt -check -recursive -diff -no-color

                        echo "Validating Terraform..."
                        terraform validate -no-color

                        echo "Terraform init and validation completed"
                    '''
                }
            }
        }

        stage('AWS: Terraform Plan') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'task-manager-aws',
                        usernameVariable: 'AWS_ACCESS_KEY_ID',
                        passwordVariable: 'AWS_SECRET_ACCESS_KEY'
                    ),
                    file(
                        credentialsId: 'task-manager-tfvars',
                        variable: 'TF_VARS_FILE'
                    )
                ]) {
                    sh '''
                        set -eu
                        set +x

                        unset AWS_PROFILE AWS_DEFAULT_PROFILE
                        unset AWS_SESSION_TOKEN AWS_SECURITY_TOKEN

                        cd "$WORKSPACE/$TF_DIR"

                        # The saved plan can contain sensitive values:
                        # owner-only permissions, never archived, deleted in post.
                        umask 077
                        rm -f "$TF_PLAN_FILE" .tfplan-*

                        echo "Creating saved Terraform plan..."
                        set +e
                        terraform plan \
                            -input=false \
                            -no-color \
                            -lock-timeout=120s \
                            -detailed-exitcode \
                            -var-file="$TF_VARS_FILE" \
                            -out="$TF_PLAN_FILE"
                        PLAN_RC=$?
                        set -e

                        case "$PLAN_RC" in
                            0) PLAN_STATUS=no-changes ;;
                            2) PLAN_STATUS=changes ;;
                            *) echo "ERROR: terraform plan failed (exit code $PLAN_RC)"; exit 1 ;;
                        esac

                        echo "Checking the plan for destroy/replace and protected resources..."
                        terraform show -json "$TF_PLAN_FILE" |
                            python3 scripts/check_plan.py \
                                --allowed-types aws_instance \
                                --protected-ids "$PROTECTED_INSTANCE_IDS" \
                                --max-creates 1 \
                                --summary-file .tfplan-summary.txt \
                                --status-file .tfplan-status \
                                --create-names-file .tfplan-create-names

                        GUARD_STATUS="$(cat .tfplan-status)"
                        if [ "$GUARD_STATUS" != "$PLAN_STATUS" ]; then
                            echo "ERROR: plan exit code says '$PLAN_STATUS' but the plan JSON says '$GUARD_STATUS'"
                            exit 1
                        fi

                        echo "Checking AWS for instances that would be duplicated..."
                        while IFS= read -r NAME; do
                            [ -n "$NAME" ] || continue
                            EXISTING="$(aws ec2 describe-instances \
                                --filters "Name=tag:Name,Values=$NAME" \
                                          "Name=instance-state-name,Values=pending,running,shutting-down,stopping,stopped" \
                                --query 'Reservations[].Instances[].InstanceId' \
                                --output text)"
                            if [ -n "$EXISTING" ] && [ "$EXISTING" != "None" ]; then
                                echo "ERROR: the plan creates an instance named '$NAME', but AWS already has: $EXISTING"
                                echo "The Terraform state may be missing or the name is already in use."
                                echo "Refusing to create a duplicate. See terraform/README.md (Troubleshooting)."
                                exit 1
                            fi
                            echo "No existing instance named '$NAME'."
                        done < .tfplan-create-names

                        sha256sum "$TF_PLAN_FILE" | cut -d' ' -f1 > .tfplan-sha256
                        echo "Saved plan: $TF_PLAN_FILE (sha256 $(cat .tfplan-sha256))"
                    '''
                }

                script {
                    env.TF_PLAN_STATUS = readFile("${env.TF_DIR}/.tfplan-status").trim()
                    env.TF_PLAN_SHA256 = readFile("${env.TF_DIR}/.tfplan-sha256").trim()

                    if (!(env.TF_PLAN_STATUS in ['changes', 'no-changes'])) {
                        error("Unexpected plan status '${env.TF_PLAN_STATUS}'")
                    }

                    if (env.TF_PLAN_STATUS == 'no-changes') {
                        echo 'No infrastructure changes required. Approval and apply will be skipped.'
                    } else {
                        echo 'Infrastructure changes required. Waiting for manual approval next.'
                    }
                }
            }
        }

        stage('AWS: Approve Infrastructure Changes') {
            when {
                environment name: 'TF_PLAN_STATUS', value: 'changes'
            }
            steps {
                script {
                    def summary = readFile("${env.TF_DIR}/.tfplan-summary.txt").trim()
                    def result

                    // No answer within 30 minutes aborts the build; nothing is applied.
                    timeout(time: 30, unit: 'MINUTES') {
                        result = input(
                            id: 'ApproveTerraformApply',
                            message: """Approve these AWS infrastructure changes?

AWS account : ${env.EXPECTED_AWS_ACCOUNT_ID}
Region      : ${env.AWS_REGION}
State key   : ${env.TF_BACKEND_KEY}
Plan SHA-256: ${env.TF_PLAN_SHA256}

Planned changes:
${summary}

Read the full plan in the 'AWS: Terraform Plan' stage log before approving.
'Approve and apply' applies exactly this saved plan (billable AWS resources).
'Abort' cancels the build; nothing is changed.""",
                            ok: 'Approve and apply',
                            submitterParameter: 'APPROVED_BY'
                            // Optional: restrict who may approve, e.g.
                            // submitter: 'your-jenkins-user-id'
                        )
                    }

                    def approver = (result instanceof Map) ? result['APPROVED_BY'] : result
                    if (!approver) {
                        error('Approval was not recorded; refusing to apply.')
                    }
                    env.TF_APPROVED_BY = approver.toString()
                    echo "Terraform plan approved by ${env.TF_APPROVED_BY}"
                }
            }
        }

        stage('AWS: Terraform Apply') {
            when {
                environment name: 'TF_PLAN_STATUS', value: 'changes'
            }
            steps {
                script {
                    if (!env.TF_APPROVED_BY?.trim()) {
                        error('No recorded approval for this plan; refusing to apply.')
                    }
                }

                // Apply-only identity: loaded only here, after approval.
                withCredentials([
                    usernamePassword(
                        credentialsId: 'task-manager-aws-apply',
                        usernameVariable: 'AWS_ACCESS_KEY_ID',
                        passwordVariable: 'AWS_SECRET_ACCESS_KEY'
                    )
                ]) {
                    sh '''
                        set -eu
                        set +x

                        unset AWS_PROFILE AWS_DEFAULT_PROFILE
                        unset AWS_SESSION_TOKEN AWS_SECURITY_TOKEN

                        cd "$WORKSPACE/$TF_DIR"

                        echo "Checking apply credential..."
                        IDENTITY="$(aws sts get-caller-identity --query '[Account,Arn]' --output text)"
                        set -- $IDENTITY
                        if [ "$1" != "$EXPECTED_AWS_ACCOUNT_ID" ]; then
                            echo "ERROR: apply credential belongs to account $1, expected $EXPECTED_AWS_ACCOUNT_ID"
                            exit 1
                        fi
                        case "$2" in
                            *":user/$EXPECTED_APPLY_IAM_USER") echo "Apply identity: $2" ;;
                            *) echo "ERROR: apply credential is $2, expected IAM user $EXPECTED_APPLY_IAM_USER"; exit 1 ;;
                        esac

                        test -f "$TF_PLAN_FILE" || {
                            echo "ERROR: saved plan $TF_PLAN_FILE not found"
                            exit 1
                        }

                        ACTUAL_SHA="$(sha256sum "$TF_PLAN_FILE" | cut -d' ' -f1)"
                        if [ "$ACTUAL_SHA" != "$TF_PLAN_SHA256" ]; then
                            echo "ERROR: saved plan changed after approval (sha256 mismatch)"
                            exit 1
                        fi

                        echo "Applying the approved saved plan (approved by $TF_APPROVED_BY)..."
                        # Applying a saved plan never re-plans and never prompts.
                        # If the state changed since planning, Terraform rejects
                        # the plan as stale and nothing is applied.
                        terraform apply \
                            -input=false \
                            -no-color \
                            -lock-timeout=300s \
                            "$TF_PLAN_FILE"

                        rm -f "$TF_PLAN_FILE"

                        echo "Provisioned EC2 instance:"
                        echo "  Instance ID: $(terraform output -raw instance_id)"
                        echo "  Public IP:   $(terraform output -raw instance_public_ip)"
                    '''
                }
            }
        }

        stage('AWS: Verify EC2 Instance') {
            steps {
                timeout(time: 20, unit: 'MINUTES') {
                    withCredentials([
                        usernamePassword(
                            credentialsId: 'task-manager-aws',
                            usernameVariable: 'AWS_ACCESS_KEY_ID',
                            passwordVariable: 'AWS_SECRET_ACCESS_KEY'
                        )
                    ]) {
                        sh '''
                            set -eu
                            set +x

                            unset AWS_PROFILE AWS_DEFAULT_PROFILE
                            unset AWS_SESSION_TOKEN AWS_SECURITY_TOKEN

                            cd "$WORKSPACE/$TF_DIR"

                            # The instance is identified from Terraform outputs, never hardcoded.
                            INSTANCE_ID="$(terraform output -raw instance_id)"
                            EXPECTED_NAME="$(terraform output -raw instance_name)"

                            case "$INSTANCE_ID" in
                                i-*) ;;
                                *) echo "ERROR: invalid instance ID from Terraform output: '$INSTANCE_ID'"; exit 1 ;;
                            esac

                            for PROTECTED in $PROTECTED_INSTANCE_IDS; do
                                if [ "$INSTANCE_ID" = "$PROTECTED" ]; then
                                    echo "ERROR: Terraform output points at protected instance $PROTECTED"
                                    exit 1
                                fi
                            done

                            echo "Checking that $INSTANCE_ID exists..."
                            ACTUAL_NAME="$(aws ec2 describe-instances \
                                --instance-ids "$INSTANCE_ID" \
                                --query "Reservations[0].Instances[0].Tags[?Key=='Name'].Value | [0]" \
                                --output text)"
                            if [ "$ACTUAL_NAME" != "$EXPECTED_NAME" ]; then
                                echo "ERROR: instance Name tag is '$ACTUAL_NAME', expected '$EXPECTED_NAME'"
                                exit 1
                            fi

                            STATE="$(aws ec2 describe-instances \
                                --instance-ids "$INSTANCE_ID" \
                                --query 'Reservations[0].Instances[0].State.Name' \
                                --output text)"
                            echo "Current state: $STATE"

                            if [ "$TF_PLAN_STATUS" = "changes" ]; then
                                echo "Waiting for the instance to reach 'running'..."
                                aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"

                                echo "Waiting for instance and system status checks (usually 2-5 minutes)..."
                                aws ec2 wait instance-status-ok --instance-ids "$INSTANCE_ID"
                                aws ec2 wait system-status-ok --instance-ids "$INSTANCE_ID"
                                echo "Status checks passed."
                            elif [ "$STATE" != "running" ]; then
                                echo "WARNING: no infrastructure changes in this build and the instance is '$STATE'."
                                echo "This pipeline does not start or stop instances."
                            fi

                            aws ec2 describe-instances \
                                --instance-ids "$INSTANCE_ID" \
                                --query "Reservations[0].Instances[0].{InstanceId:InstanceId,State:State.Name,Type:InstanceType,PublicIp:PublicIpAddress,PrivateIp:PrivateIpAddress,AZ:Placement.AvailabilityZone}" \
                                --output table

                            aws ec2 describe-instance-status \
                                --include-all-instances \
                                --instance-ids "$INSTANCE_ID" \
                                --query "InstanceStatuses[0].{State:InstanceState.Name,InstanceCheck:InstanceStatus.Status,SystemCheck:SystemStatus.Status}" \
                                --output table

                            echo "EC2 verification completed: $INSTANCE_ID ($EXPECTED_NAME)"
                        '''
                    }
                }
            }
        }

        stage('AWS: Deploy App (Ansible)') {
            steps {
                timeout(time: 30, unit: 'MINUTES') {
                    withCredentials([
                        // Read-only AWS identity: only used to read the Terraform outputs.
                        usernamePassword(
                            credentialsId: 'task-manager-aws',
                            usernameVariable: 'AWS_ACCESS_KEY_ID',
                            passwordVariable: 'AWS_SECRET_ACCESS_KEY'
                        ),
                        sshUserPrivateKey(
                            credentialsId: 'task-manager-ec2-ssh',
                            keyFileVariable: 'EC2_SSH_KEY',
                            usernameVariable: 'EC2_SSH_USER'
                        ),
                        file(
                            credentialsId: 'task-manager-ec2-env',
                            variable: 'APP_ENV_FILE'
                        )
                    ]) {
                        sh '''
                            set -eu
                            set +x

                            unset AWS_PROFILE AWS_DEFAULT_PROFILE
                            unset AWS_SESSION_TOKEN AWS_SECURITY_TOKEN

                            # Target comes from Terraform outputs, never hardcoded.
                            cd "$WORKSPACE/$TF_DIR"
                            INSTANCE_ID="$(terraform output -raw instance_id)"
                            EC2_HOST="$(terraform output -raw instance_public_ip)"

                            for PROTECTED in $PROTECTED_INSTANCE_IDS; do
                                if [ "$INSTANCE_ID" = "$PROTECTED" ]; then
                                    echo "ERROR: refusing to deploy to protected instance $PROTECTED"
                                    exit 1
                                fi
                            done

                            case "$EC2_HOST" in
                                ''|*[!0-9.]*)
                                    echo "ERROR: no valid public IP in Terraform outputs ('$EC2_HOST')."
                                    echo "Is the instance running? A stopped instance has no public IP."
                                    exit 1 ;;
                            esac
                            echo "Deploying to $INSTANCE_ID at $EC2_HOST"
                            printf '%s\\n' "$EC2_HOST" > "$WORKSPACE/.ec2-public-ip"

                            ansible-playbook --version | head -1

                            cd "$WORKSPACE/ansible"
                            export ANSIBLE_CONFIG="$WORKSPACE/ansible/ansible.cfg"
                            export ANSIBLE_NOCOLOR=1
                            export EC2_PUBLIC_HOST="$EC2_HOST"
                            export APP_ENV_FILE DOCKERHUB_NAMESPACE IMAGE_TAG SEED_DEMO_DATA

                            ansible-playbook --syntax-check -i "$EC2_HOST," deploy.yml

                            ansible-playbook \
                                -i "$EC2_HOST," \
                                -u "$EC2_SSH_USER" \
                                --private-key "$EC2_SSH_KEY" \
                                deploy.yml
                        '''
                    }
                }
            }
        }

        stage('AWS: Verify Public App') {
            steps {
                sh '''
                    set -eu

                    EC2_HOST="$(cat "$WORKSPACE/.ec2-public-ip")"
                    APP_URL="http://$EC2_HOST:$EC2_APP_PORT"

                    echo "Checking the frontend at $APP_URL/ ..."
                    CODE=000
                    for ATTEMPT in 1 2 3 4 5 6 7 8 9 10 11 12; do
                        CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$APP_URL/" || true)"
                        [ "$CODE" = "200" ] && break
                        echo "  attempt $ATTEMPT: HTTP $CODE, retrying in 5s"
                        sleep 5
                    done
                    if [ "$CODE" != "200" ]; then
                        echo "ERROR: frontend returned HTTP $CODE (expected 200)"
                        exit 1
                    fi
                    echo "Frontend: HTTP 200"

                    # Without a login the API must answer 401: this proves
                    # browser -> nginx (client) -> Node API (server) -> auth works.
                    API_CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$APP_URL/api/tasks" || true)"
                    if [ "$API_CODE" != "401" ]; then
                        echo "ERROR: $APP_URL/api/tasks returned HTTP $API_CODE (expected 401)"
                        exit 1
                    fi
                    echo "API through nginx: HTTP 401 without login (as expected)"

                    echo "========================================"
                    echo "Task Manager is live: $APP_URL"
                    echo "========================================"
                '''
            }
        }
    }

    post {
        always {
            // Never leave a saved plan (may contain sensitive values) in the workspace.
            sh(
                label: 'Remove saved Terraform plan',
                script: 'rm -f "$WORKSPACE/$TF_DIR/"*.tfplan "$WORKSPACE/$TF_DIR/".tfplan-*',
                returnStatus: true
            )
        }

        success {
            echo 'Task Manager CI/CD pipeline completed successfully!'
        }

        aborted {
            echo 'Pipeline aborted. If it stopped at the approval step (rejected or timed out), no AWS changes were applied.'
        }

        failure {
            echo 'Task Manager CI/CD pipeline failed. Check Jenkins console output.'
        }
    }
}
