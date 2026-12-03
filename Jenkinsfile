stage('Verify Terraform') {
    steps {
        sh '''
            set -eu
            terraform --version
            aws --version
        '''
    }
}

stage('Terraform Init, Validate and Plan') {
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
            dir('terraform') {
                sh '''
                    set -eu
                    set +x

                    unset AWS_PROFILE
                    unset AWS_DEFAULT_PROFILE

                    export AWS_REGION=ap-southeast-2
                    export AWS_DEFAULT_REGION=ap-southeast-2
                    export TF_IN_AUTOMATION=true

                    echo "Initializing Terraform..."
                    terraform init -input=false

                    echo "Validating Terraform..."
                    terraform validate

                    echo "Checking AWS infrastructure..."
                    terraform plan \
                        -input=false \
                        -lock-timeout=60s \
                        -var-file="$TF_VARS_FILE"

                    echo "Terraform checks completed"
                '''
            }
        }
    }
}